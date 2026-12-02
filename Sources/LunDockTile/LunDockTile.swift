import AppKit
import LunIcon

/// Lun's Dock tile while Lun isn't running: the icon it last wore, drawn by
/// the same code the app drew it with. The Dock loads this from
/// Lun.app/Contents/PlugIns/LunDockTile.docktileplugin, named by the app's
/// NSDockTilePlugIn key, and keeps it while Lun is kept in the Dock.
///
/// The choice is read from Lun's own defaults, and heard about as it
/// changes from the app's notification, which names the copy of Lun that
/// sent it: a build somewhere else, with the same identifier, is not this
/// tile's business.
@objc(LunDockTilePlugIn)
final class LunDockTilePlugIn: NSObject, NSDockTilePlugIn {
    private var tile: NSDockTile?
    private var listening = false

    /// The app around this plug-in: Contents/PlugIns/<this> is two folders in.
    private var app: Bundle? {
        let plugIn = Bundle(for: LunDockTilePlugIn.self).bundleURL
        return Bundle(url: plugIn.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
    }

    func setDockTile(_ dockTile: NSDockTile?) {
        tile = dockTile
        guard dockTile != nil else {
            DistributedNotificationCenter.default().removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            listening = false
            return
        }
        if !listening {
            // Any sender, sorted out in changed(_:): the same app can be
            // spelled two ways (/tmp and /private/tmp), and an exact match
            // on the object heard nothing.
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(changed(_:)),
                                                                name: AppIconChoice.changed, object: nil,
                                                                suspensionBehavior: .deliverImmediately)
            // The Dock hands over the tile once, when it loads the plug-in,
            // and the app's word may not reach it: read the choice again
            // when this copy of Lun quits, which is when the tile shows.
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(quit(_:)),
                                                              name: NSWorkspace.didTerminateApplicationNotification, object: nil)
            listening = true
        }
        show(stored())
    }

    /// Whether `path` is this plug-in's app, however it is spelled.
    private func isMine(_ path: String?) -> Bool {
        guard let path, let mine = app?.bundleURL else { return false }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path == mine.resolvingSymlinksInPath().path
    }

    @objc private func quit(_ note: Notification) {
        guard let gone = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              isMine(gone.bundleURL?.path)
        else { return }
        let choice = stored()
        DispatchQueue.main.async { self.show(choice) }
    }

    /// What Lun's defaults say it chose.
    private func stored() -> (icon: AppIcon, wash: IconWash?) {
        guard let domain = app?.bundleIdentifier as CFString? else { return (.standard, nil) }
        CFPreferencesAppSynchronize(domain)
        return AppIconChoice.read(icon: CFPreferencesCopyAppValue(AppIconChoice.key as CFString, domain),
                                  wash: CFPreferencesCopyAppValue(AppIconChoice.washKey as CFString, domain),
                                  angle: CFPreferencesCopyAppValue(AppIconChoice.angleKey as CFString, domain))
    }

    @objc private func changed(_ note: Notification) {
        guard isMine(note.object as? String) else { return }
        let info = note.userInfo
        let choice = info?[AppIconChoice.key] == nil ? stored()
            : AppIconChoice.read(icon: info?[AppIconChoice.key], wash: info?[AppIconChoice.washKey], angle: info?[AppIconChoice.angleKey])
        DispatchQueue.main.async { self.show(choice) }
    }

    /// Papir is the bundled icon: no view of ours, and the Dock shows the
    /// app's own, in whichever of macOS's icon styles is on.
    private func show(_ choice: (icon: AppIcon, wash: IconWash?)) {
        guard let tile else { return }
        if choice.icon == .standard {
            tile.contentView = nil
        } else {
            let view = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
            view.image = AppIconArt.dock(choice.icon, wash: choice.wash)
            view.imageScaling = .scaleProportionallyUpOrDown
            tile.contentView = view
        }
        tile.display()
    }
}
