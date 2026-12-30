import Foundation

/// La página que se carga en la vista web: el hueco del vídeo, el MusicKit JS de Apple tal como lo sirve Apple y
/// un puente propio que recibe órdenes y manda avisos.
public struct VideoPage: Sendable {
    /// Etiqueta `<script>` que trae MusicKit.
    let library: String
    let baseURL: URL

    /// La de verdad. MusicKit JS se pide siempre a Apple: su licencia no deja copiarlo en la app.
    /// El origen es el de la web de Apple Music, que es para quien vale el token de la app.
    public static let apple = VideoPage(
        library: #"<script src="https://js-cdn.music.apple.com/musickit/v3/musickit.js" async onerror="presto.fail('SCRIPT')"></script>"#,
        baseURL: URL(string: "https://music.apple.com/")!
    )

    /// Para las pruebas: el mismo puente con un MusicKit de mentira, sin red.
    init(fakeLibrary script: String) {
        library = "<script>\(script)</script>"
        baseURL = URL(string: "about:blank")!
    }

    private init(library: String, baseURL: URL) {
        self.library = library
        self.baseURL = baseURL
    }

    var html: String {
        """
        <!doctype html><html><head><meta charset="utf-8"><style>
        html,body{margin:0;height:100%;background:#000;overflow:hidden}
        #apple-music-video-container,video{width:100%;height:100%}
        video{object-fit:contain}
        </style><script>\(Self.bridge)</script></head>
        <body><div id="apple-music-video-container"></div>\(library)</body></html>
        """
    }

    static let handler = "presto"

    /// `presto.start` no contesta con el resultado: todo lo que pasa llega como aviso, también los fallos.
    private static let bridge = """
    const presto = {
      post(message) { webkit.messageHandlers.\(handler).postMessage(message) },
      fail(reason) { this.post({kind: 'error', reason: String(reason || 'UNKNOWN')}) },
      video() { return document.querySelector('#apple-music-video-container video') },
      time() {
        const v = this.video(), m = this.music;
        if (!m) return;
        const duration = v && isFinite(v.duration) ? v.duration : m.currentPlaybackDuration;
        this.post({kind: 'time', position: v ? v.currentTime : m.currentPlaybackTime, duration: duration || 0});
      },
      async library() {
        for (let i = 0; i < 300 && typeof MusicKit === 'undefined'; i++) await new Promise(r => setTimeout(r, 50));
        if (typeof MusicKit === 'undefined') throw {reason: 'TIMEOUT'};
      },
      async open(app, user, store) {
        if (this.music) return this.music;
        await this.library();
        const m = await MusicKit.configure({developerToken: app, app: {name: 'Presto', build: '1'}, storefrontId: store});
        m.musicUserToken = user;
        // Sin esto cree que la cuenta es de la tienda «us» y rechaza los vídeos de cualquier otra.
        await m.me();
        m.addEventListener('playbackStateDidChange', () => { this.time(); this.post({kind: 'state', value: m.playbackState}) });
        m.addEventListener('playbackTimeDidChange', () => this.time());
        m.addEventListener('playbackDurationDidChange', () => this.time());
        m.addEventListener('mediaPlaybackError', e => this.fail(e && (e.reason || e.name)));
        return this.music = m;
      },
      async start(app, user, store, id, volume) {
        try {
          const m = await this.open(app, user, store);
          m.volume = volume;
          await m.setQueue({musicVideo: id});
          if (m.previewOnly) throw {reason: 'PREVIEW_ONLY'};
          await m.play();
        } catch (e) { this.fail(e && (e.reason || e.name)) }
      },
      async run(order) {
        try { if (this.music) await order(this.music) } catch (e) { this.fail(e && (e.reason || e.name)) }
      }
    };
    """
}
