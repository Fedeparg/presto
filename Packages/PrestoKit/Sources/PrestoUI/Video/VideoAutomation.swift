import Foundation

/// Lo que necesitan las pruebas para mirar y mover la ventana de vídeo desde código.
extension UIAutomation {
    public static var videoStaysOnTop: Bool {
        get { UserDefaults.standard.bool(forKey: VideoScene.staysOnTopKey) }
        set { UserDefaults.standard.set(newValue, forKey: VideoScene.staysOnTopKey) }
    }
}
