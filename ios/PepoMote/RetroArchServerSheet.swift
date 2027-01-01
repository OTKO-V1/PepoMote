import SwiftUI
import CoreImage.CIFilterBuiltins

struct RetroArchServerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var server = RetroArchServerManager.shared

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 8) {
                        Text(server.isRunning ? "Servidor RetroArch Activo" : "Servidor RetroArch Detenido")
                            .font(.title2.bold())
                            .foregroundColor(.white)

                        Text(server.statusText)
                            .font(.subheadline)
                            .foregroundColor(.gray)

                        Button(action: { server.toggle() }) {
                            Text(server.isRunning ? "Detener Servidor" : "Iniciar Servidor RetroArch")
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(server.isRunning ? Color.red : Color.green)
                                .cornerRadius(14)
                        }
                        .padding(.top, 6)
                    }
                    .padding()
                    .background(Color(white: 0.14))
                    .cornerRadius(16)

                    VStack(spacing: 12) {
                        HStack {
                            Text("Escanea este QR con tu iPhone")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Button("Actualizar IP") { server.refreshIP() }
                                .font(.caption.bold())
                        }

                        if let qr = generateQRCode(from: server.pairURL) {
                            Image(uiImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 210, height: 210)
                                .padding(12)
                                .background(Color.white)
                                .cornerRadius(14)
                        }

                        HStack {
                            Text("IP del iPad:")
                                .foregroundColor(.gray)
                            Spacer()
                            Text("\(server.localIP):26761")
                                .font(.system(.body, design: .monospaced).bold())
                                .foregroundColor(.white)
                        }

                        HStack {
                            Text("Código de 4 dígitos:")
                                .foregroundColor(.gray)
                            Spacer()
                            Text(server.pairCode)
                                .font(.system(.title2, design: .monospaced).bold())
                                .foregroundColor(.yellow)
                        }

                        Toggle("Mantener activo en segundo plano (Audio silencioso)", isOn: $server.keepAliveAudio)
                            .font(.footnote)
                            .foregroundColor(.white)
                    }
                    .padding()
                    .background(Color(white: 0.14))
                    .cornerRadius(16)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Mandos conectados (\(server.connectedClients.count)/4)")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Text("Paquetes: \(server.packetCount)")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.gray)
                        }

                        if server.connectedClients.isEmpty {
                            Text("Ningún móvil conectado todavía. Escanea el QR desde PepoMote en tu iPhone SE 3.")
                                .font(.footnote)
                                .foregroundColor(.gray)
                        } else {
                            ForEach(server.connectedClients, id: \.self) { client in
                                Text(client)
                                    .font(.subheadline.bold())
                                    .foregroundColor(.green)
                            }
                        }
                    }
                    .padding()
                    .background(Color(white: 0.14))
                    .cornerRadius(16)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Configuración única en RetroArch (iPad)")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text("1. Abre RetroArch > Ajustes > Entrada > Mando en red > Activar Mando en red (Jugador 1) = SÍ.")
                            .font(.footnote)
                            .foregroundColor(.gray)
                        Text("2. Ajustes > Red > Comandos de red = SÍ (puerto 55355).")
                            .font(.footnote)
                            .foregroundColor(.gray)
                        Text("3. Archivo de configuración > Guardar configuración actual y reinicia RetroArch.")
                            .font(.footnote)
                            .foregroundColor(.gray)
                    }
                    .padding()
                    .background(Color(white: 0.14))
                    .cornerRadius(16)
                }
                .padding()
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Receptor RetroArch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear { server.refreshIP() }
    }

    private func generateQRCode(from string: String) -> UIImage? {
        guard !string.isEmpty else { return nil }
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
