import SwiftUI

@MainActor
struct RootView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var link = LinkState.shared
    @ObservedObject private var updates = UpdateManager.shared
    @State private var showRetroServer = false

    private var canOfferUpdate: Bool {
        !model.scanning && (model.screen == .home || model.screen == .settings)
    }

    private var orientationMask: UIInterfaceOrientationMask {
        guard model.screen == .controller, Route.forcesLandscape(link.link, link.intent) else { return .all }
        if Route.wiiLandscapeNunchuk(link.link) {
            return LandscapeSide.effective(saved: model.nunchukSide, provisional: model.nunchukSideProvisional).mask
        }
        return LandscapeSide.effective(saved: model.gamePadSide, provisional: model.gamePadSideProvisional).mask
    }

    var body: some View {
        ZStack {
            Pepo.background.ignoresSafeArea()
            screenView
                .id(model.screen)
                .transition(.opacity)
            if model.screen == .home {
                VStack {
                    HStack {
                        Spacer()
                        Button(action: { showRetroServer = true }) {
                            HStack(spacing: 6) {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                Text("Servidor RetroArch")
                            }
                            .font(PepoFont.bodyMedium())
                            .foregroundColor(Pepo.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Pepo.card)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Pepo.cardBorder, lineWidth: 1.5))
                        }
                        .padding(.top, 14)
                        .padding(.trailing, 16)
                    }
                    Spacer()
                }
            }
            if let t = model.toast {
                ToastView(text: t)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.screen)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .pepoImmersive()
        .onReceive(link.$link) { l in
            if case .failed(let code, let msg) = l { model.onLinkFailed(code: code, msg: msg) }
        }
        .onChange(of: orientationMask) { m in OrientationLock.set(m) }
        .onChange(of: canOfferUpdate) { updates.setPresentationAllowed($0) }
        .onAppear {
            OrientationLock.set(orientationMask)
            updates.setPresentationAllowed(canOfferUpdate)
            updates.setForeground(UIApplication.shared.applicationState == .active)
        }
        .sheet(item: $updates.offer) { release in
            UpdateOfferSheet(release: release)
                .onAppear { updates.markOfferPresented(release) }
        }
        .sheet(isPresented: $showRetroServer) {
            RetroArchServerSheet()
        }
        .fullScreenCover(isPresented: $model.scanning) {
            QRScannerScreen { contents in
                model.scanning = false
                if let contents { model.onPairContent(contents) }
            }
        }
    }

    @ViewBuilder
    private var screenView: some View {
        switch model.screen {
        case .onboarding:
            OnboardingScreen {
                AppPrefs.onboarded = true
                model.screen = .home
            }
        case .home:
            HomeScreen()
        case .pair:
            PairScreen()
        case .settings:
            SettingsScreen()
        case .nunchuk:
            NunchukScreen(onDisconnect: { model.disconnectNunchuk() })
        case .controller:
            ControllerRoute()
        }
    }
}

struct ControllerRoute: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var link = LinkState.shared

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            Group {
                switch Route.route(link.link, link.intent) {
                case .gamePad:
                    GamePadScreen(onDisconnect: { model.disconnect() })
                case .nunchuk:
                    NunchukScreen(onDisconnect: { model.disconnect() })
                case .wii:
                    let showChips = !model.controllerDolphinOnly && AppPrefs.showDolphinChips
                    if landscape {
                        if Route.wiiLandscapeNunchuk(link.link) {
                            WiimoteNunchukScreen(showChips: showChips, onDisconnect: { model.disconnect() })
                        } else {
                            ControllerLandscapeScreen(showChips: showChips, onDisconnect: { model.disconnect() })
                        }
                    } else {
                        ControllerScreen(showChips: showChips, onDisconnect: { model.disconnect() })
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

struct ToastView: View {
    let text: String

    var body: some View {
        VStack {
            Spacer()
            Text(text)
                .font(PepoFont.bodyMedium())
                .foregroundColor(Pepo.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Pepo.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Pepo.cardBorder, lineWidth: 1.5))
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
        }
        .allowsHitTesting(false)
    }
}

extension View {
    @ViewBuilder
    func pepoImmersive() -> some View {
        if #available(iOS 16.0, *) {
            self.statusBarHidden(true).persistentSystemOverlays(.hidden)
        } else {
            self.statusBar(hidden: true)
        }
    }
}
