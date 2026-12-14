import SwiftUI
import AVKit
import AVFoundation
import UniformTypeIdentifiers
import PhotosUI
import CoreTransferable
import WebKit
import Combine

@main
struct CarMirrorApp: App {
    var body: some Scene {
        WindowGroup { MainTabs().preferredColorScheme(.dark) }
    }
}

struct ImportedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: target)
            return ImportedMovie(url: target)
        }
    }
}

struct AirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = .systemMint
        view.accessibilityLabel = "Escolher dispositivo AirPlay"
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct NativePlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = false
        controller.showsPlaybackControls = true
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

struct ContentView: View {
    @State private var player = AVPlayer()
    @State private var title = "Nenhum vídeo selecionado"
    @State private var filePicker = false
    @State private var photo: PhotosPickerItem?
    @State private var error: String?
    @State private var busy = false
    @State private var external = false
    @State private var temporaryMovie: URL?
    @State private var observation: NSKeyValueObservation?
    private let accent = Color(red: 0.29, green: 0.91, blue: 0.77)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Image(systemName: "car.side.fill").font(.title2).foregroundStyle(accent)
                    Text("CarMirror").font(.system(size: 30, weight: .bold, design: .rounded))
                    Spacer()
                    Text("02").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Text("O teu cinema, com o carro parado.").font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Image(systemName: "airplay.video").font(.title2).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(external ? "Vídeo em saída externa" : "Ligar por AirPlay").font(.headline)
                        Text(external ? "Confirma a imagem no destino." : "Seleciona um destino compatível.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    AirPlayPicker().frame(width: 50, height: 50).background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                }.padding(16).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 22))
                VStack(alignment: .leading, spacing: 12) {
                    Text("A REPRODUZIR").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(accent)
                    ZStack {
                        RoundedRectangle(cornerRadius: 18).fill(.black)
                        if player.currentItem != nil {
                            NativePlayer(player: player).clipShape(RoundedRectangle(cornerRadius: 18))
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "play.rectangle").font(.system(size: 46, weight: .light))
                                Text("Seleciona um vídeo para começar").font(.caption)
                            }.foregroundStyle(.secondary)
                        }
                    }.aspectRatio(16.0 / 9.0, contentMode: .fit)
                    Text(title).font(.subheadline.weight(.medium)).lineLimit(2)
                    if busy { ProgressView("A importar vídeo…").font(.caption) }
                }
                VStack(spacing: 12) {
                    PhotosPicker(selection: $photo, matching: .videos) {
                        Label("Escolher das Fotografias", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity).padding(.vertical, 8)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                    Button { filePicker = true } label: {
                        Label("Abrir ficheiro de vídeo", systemImage: "folder").frame(maxWidth: .infinity).padding(.vertical, 8)
                    }.buttonStyle(.bordered).tint(.white)
                    Button { loadDemo() } label: {
                        Label("Testar com vídeo de demonstração", systemImage: "play.circle").frame(maxWidth: .infinity).padding(.vertical, 8)
                    }.buttonStyle(.bordered).tint(.white)
                }.disabled(busy)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(accent)
                    Text("Utiliza apenas com o carro estacionado. CarPlay sem fios não garante AirPlay de vídeo. Esta app transmite vídeos, não o ecrã completo do iPhone.").font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(22)
        }
        .background(Color(red: 0.04, green: 0.07, blue: 0.09).ignoresSafeArea())
        .task {
            player.allowsExternalPlayback = true
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo, options: [])
                try AVAudioSession.sharedInstance().setActive(true)
            } catch { self.error = error.localizedDescription }
            observation = player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { observed, _ in
                let active = observed.isExternalPlaybackActive
                DispatchQueue.main.async { external = active }
            }
        }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: [.movie]) { result in
            do {
                let source = try result.get()
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                try FileManager.default.copyItem(at: source, to: dest)
                load(dest, name: source.lastPathComponent, temporary: true)
            } catch { self.error = error.localizedDescription }
        }
        .onChange(of: photo) { _, selected in
            guard let selected else { return }
            busy = true
            Task { @MainActor in
                defer { busy = false; photo = nil }
                do {
                    guard let movie = try await selected.loadTransferable(type: ImportedMovie.self) else {
                        error = "Não foi possível importar o vídeo."; return
                    }
                    load(movie.url, name: "Vídeo das Fotografias", temporary: true)
                } catch { self.error = error.localizedDescription }
            }
        }
        .alert("CarMirror", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func load(_ url: URL, name: String, temporary: Bool = false) {
        player.pause()
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        if let old = temporaryMovie { try? FileManager.default.removeItem(at: old) }
        temporaryMovie = temporary ? url : nil
        title = name
        player.play()
    }

    private func loadDemo() {
        guard let url = Bundle.main.url(forResource: "Demo", withExtension: "mp4") else {
            error = "O vídeo de demonstração não está disponível."; return
        }
        load(url, name: "CarMirror · Demonstração")
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            BrowserView()
                .tabItem { Label("Browser", systemImage: "globe") }
            ContentView()
                .tabItem { Label("Vídeos", systemImage: "play.rectangle") }
        }.tint(.mint)
    }
}

@MainActor
final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    @Published var address = ""
    @Published var showingHome = true
    @Published var canBack = false
    @Published var canForward = false
    @Published var loading = false
    @Published var message: String?
    @Published private(set) var favorites: [String] = UserDefaults.standard.stringArray(forKey: "browserFavorites") ?? []

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func navigate(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        var destination: URL?
        if let url = URL(string: value), let scheme = url.scheme?.lowercased(),
           ["https", "http"].contains(scheme), url.host != nil {
            destination = url
        } else if !value.contains(where: { $0.isWhitespace }), value.contains("."), !value.contains("://") {
            destination = URL(string: "https://" + value)
        } else {
            var query = URLComponents(string: "https://www.google.com/search")
            query?.queryItems = [URLQueryItem(name: "q", value: value)]
            destination = query?.url
        }
        guard let destination, destination.host != nil else {
            message = "Endereço inválido."; return
        }
        showingHome = false
        message = nil
        address = destination.absoluteString
        webView.load(URLRequest(url: destination))
    }
    func home() {
        webView.stopLoading()
        webView.pauseAllMediaPlayback(completionHandler: nil)
        showingHome = true
        address = ""
        loading = false
    }
    func back() { if webView.canGoBack { webView.goBack() } }
    func forward() { if webView.canGoForward { webView.goForward() } }
    func refresh() { webView.reload() }
    func stop() { webView.stopLoading(); loading = false }
    var currentFavorite: Bool { webView.url.map { favorites.contains($0.absoluteString) } ?? false }
    func toggleFavorite() {
        guard let url = webView.url, ["https", "http"].contains(url.scheme ?? "") else { return }
        let value = url.absoluteString
        if let i = favorites.firstIndex(of: value) { favorites.remove(at: i) }
        else { favorites.append(value) }
        UserDefaults.standard.set(favorites, forKey: "browserFavorites")
    }
    private func sync() {
        if !showingHome, let url = webView.url { address = url.absoluteString }
        canBack = webView.canGoBack
        canForward = webView.canGoForward
        loading = webView.isLoading && !showingHome
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { sync() }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { sync() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { sync(); loading = false }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    private func failed(_ error: Error) {
        sync(); loading = false
        if (error as NSError).code != NSURLErrorCancelled && !showingHome { message = error.localizedDescription }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           navigationAction.targetFrame?.isMainFrame != false,
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.cancel)
            message = "Este endereço requer uma aplicação externa."
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let scheme = navigationAction.request.url?.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

struct WebSurface: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct BrowserView: View {
    @StateObject private var model = BrowserModel()
    @FocusState private var addressFocused: Bool
    @State private var fullScreen = false
    @State private var showHelp = false
    private let background = Color(red: 0.04, green: 0.07, blue: 0.09)
    private let shortcuts = [
        ("YouTube", "https://www.youtube.com", "play.rectangle.fill", Color.red),
        ("Netflix", "https://www.netflix.com", "film.fill", Color.red),
        ("Twitch", "https://www.twitch.tv", "gamecontroller.fill", Color.purple),
        ("Google", "https://www.google.com", "magnifyingglass", Color.blue)
    ]
    var body: some View {
        VStack(spacing: 0) {
            if !fullScreen { header; addressBar }
            if model.loading { ProgressView().tint(.mint).frame(maxWidth: .infinity) }
            ZStack {
                WebSurface(webView: model.webView).opacity(model.showingHome ? 0 : 1).allowsHitTesting(!model.showingHome)
                if model.showingHome { homePage }
                if fullScreen {
                    VStack { HStack { Spacer(); Button { fullScreen = false } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left").padding(14).background(.black.opacity(0.85), in: Circle())
                    }.accessibilityLabel("Sair do ecrã inteiro") }; Spacer() }.padding(12)
                }
            }
            if !fullScreen { toolbar }
        }
        .background(background.ignoresSafeArea())
        .toolbar(fullScreen ? .hidden : .visible, for: .tabBar)
        .alert("CarMirror", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) { model.message = nil }
        } message: { Text(model.message ?? "") }
        .sheet(isPresented: $showHelp) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Ligar ao carro").font(.largeTitle.bold())
                        Text("1. Estaciona o carro e liga o CarPlay normalmente.\n\n2. Abre um vídeo num site compatível.\n\n3. Seleciona o destino de vídeo através do botão AirPlay do leitor ou da app.\n\n4. Se o carro não aparecer como destino de vídeo, não é possível usar este método.")
                        Text("O browser funciona no iPhone. A saída AirPlay transmite apenas multimédia autorizada pelo site e pelo carro. Não espelha páginas web nem desbloqueia vídeo em movimento. Netflix e outros serviços podem bloquear o WebKit ou a transmissão por DRM.").foregroundStyle(.secondary)
                    }.padding(24)
                }.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { showHelp = false } } }
            }.presentationDragIndicator(.visible)
        }
    }
    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "car.side.fill").foregroundStyle(.mint).font(.title2)
            Text("CarMirror").font(.title2.bold())
            Text("2.0").font(.caption.monospaced()).foregroundStyle(.secondary)
            Spacer()
            Button { showHelp = true } label: { Image(systemName: "info.circle").font(.title2) }.accessibilityLabel("Ajuda")
            AirPlayPicker().frame(width: 44, height: 44).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }.padding(.horizontal, 18).padding(.vertical, 8)
    }
    private var addressBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Pesquisar ou escrever endereço", text: $model.address)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.webSearch)
                .submitLabel(.go).focused($addressFocused)
                .onSubmit { go(model.address) }
            Button { if model.loading { model.stop() } else { go(model.address) } } label: {
                Image(systemName: model.loading ? "xmark.circle.fill" : "arrow.right.circle.fill").font(.title2).foregroundStyle(.mint)
            }.accessibilityLabel(model.loading ? "Parar" : "Abrir endereço")
        }.padding(12).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal, 16).padding(.bottom, 10)
    }
    private var homePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("O teu conteúdo,\nonde estiveres.").font(.system(size: 32, weight: .bold, design: .rounded))
                    Text("Navega no iPhone. Vê vídeos no carro quando estacionado, se o sistema for compatível.").font(.subheadline).foregroundStyle(.secondary)
                }.padding(.top, 12)
                Text("ATALHOS").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(.mint)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(shortcuts.indices, id: \.self) { i in
                        Button { go(shortcuts[i].1) } label: {
                            VStack(alignment: .leading, spacing: 14) {
                                Image(systemName: shortcuts[i].2).font(.system(size: 30)).foregroundStyle(shortcuts[i].3)
                                Text(shortcuts[i].0).font(.headline).foregroundStyle(.white)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(.plain)
                    }
                }
                if !model.favorites.isEmpty {
                    Text("FAVORITOS").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(.mint)
                    ForEach(model.favorites, id: \.self) { url in
                        Button { go(url) } label: { Label(url, systemImage: "star.fill").lineLimit(1).font(.subheadline) }.tint(.white)
                    }
                }
                Button { showHelp = true } label: {
                    HStack { Image(systemName: "airplay.video"); Text("Como ligar ao CarPlay"); Spacer(); Image(systemName: "chevron.right") }.padding(14).background(Color.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                }.tint(.mint)
            }.padding(20)
        }.background(background)
    }
    private var toolbar: some View {
        HStack {
            Button { model.back() } label: { Image(systemName: "chevron.left") }.disabled(!model.canBack || model.showingHome).accessibilityLabel("Voltar")
            Spacer()
            Button { model.forward() } label: { Image(systemName: "chevron.right") }.disabled(!model.canForward || model.showingHome).accessibilityLabel("Avançar")
            Spacer()
            Button { model.home(); fullScreen = false; addressFocused = false } label: { Image(systemName: "house") }.accessibilityLabel("Início")
            Spacer()
            Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.disabled(model.showingHome).accessibilityLabel("Recarregar")
            Spacer()
            Button { model.toggleFavorite() } label: { Image(systemName: model.currentFavorite && !model.showingHome ? "star.fill" : "star") }.disabled(model.showingHome).accessibilityLabel("Favorito")
            Spacer()
            Button { addressFocused = false; fullScreen.toggle() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.disabled(model.showingHome).accessibilityLabel("Ecrã inteiro")
        }.font(.title3).padding(.horizontal, 22).padding(.vertical, 14).background(background)
    }
    private func go(_ address: String) { addressFocused = false; model.navigate(address) }
}
