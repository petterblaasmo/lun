import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

// File › Share…: the page, wherever the Mac would send it — Mail, Messages,
// AirDrop, Notes, anything else registered. Safari has a button for this on
// its toolbar; this app has no toolbar, so it lives in the File menu instead,
// and as Share… in a tab's right-click menu and the address's (#349). There
// SwiftUI's ShareLink gives AppKit's standard share item, which opens the
// same picker. A submenu of the services would be built from
// NSSharingService.sharingServices(forItems:), which macOS 13 deprecated in
// favour of that item.
//
// File › Share… also offers QR Code, as Chrome does (#530): the address as a
// code a phone's camera opens, for a phone AirDrop and Handoff don't reach.
// Made on this Mac, nothing sent anywhere.

extension Tab {
    /// What Share sends: the address of a page on the web. A file's
    /// address would send the file itself, and Lun's own pages and a
    /// data: or blob: address mean nothing on another device.
    var shareLink: URL? {
        guard let url = address, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }
}

extension Browser {
    /// With no button to open under, the picker opens from the top right
    /// corner of the page, about where Safari keeps its Share button: just
    /// under the row when the tabs are across the top, and beside the
    /// column's page otherwise. The window's own corner is the fallback.
    /// A small window with the keys shares its own page, from its own
    /// corner (see filed).
    func share(in key: NSWindow? = NSApp.keyWindow) {
        let tab = filed(in: key)
        let little = LittleWindow.owning(key) == nil ? nil : key
        guard let url = tab?.shareLink, let window = little ?? self.window ?? Links.window,
              let view = tab?.built.flatMap({ $0.window === window ? $0 : nil }) ?? window.contentView
        else { return }
        // A few points in from the corner, so the arrow points at the page
        // rather than at its edge. Flipped or not, the picker hangs below.
        let inset: CGFloat = 12
        let y = view.isFlipped ? inset : view.bounds.maxY - inset
        let anchor = NSRect(x: view.bounds.maxX - inset, y: y, width: 1, height: 1)
        let edge: NSRectEdge = view.isFlipped ? .maxY : .minY
        let picker = NSSharingServicePicker(items: [url])
        LinkCode.offer.code = { [weak view] in
            guard let view, view.window != nil else { return }
            LinkCode.show(url, relativeTo: anchor, of: view, preferredEdge: edge)
        }
        picker.delegate = LinkCode.offer
        picker.show(relativeTo: anchor, of: view, preferredEdge: edge)
    }
}

/// The address as a QR code, in a popover where the share picker was.
struct LinkCode: View {
    let url: URL
    static let side: CGFloat = 176

    /// The code, black on white, a square of `side` points' worth of
    /// modules. Nil for an address too long for a code.
    static func image(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage, code.extent.width > 0 else { return nil }
        // Whole pixels a module, so no module is blurred into the next.
        let scale = (side * 2 / code.extent.width).rounded(.down)
        let big = code.transformed(by: CGAffineTransform(scaleX: max(scale, 1), y: max(scale, 1)))
        return CIContext().createCGImage(big, from: big.extent)
    }

    var body: some View {
        VStack(spacing: 10) {
            if let code = LinkCode.image(for: url) {
                Image(decorative: code, scale: 2)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: LinkCode.side, height: LinkCode.side)
                    // White in dark mode too: a camera reads dark on light.
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(.white))
                Text("Point a phone's camera at it")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
            } else {
                Text("This address is too long for a code")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
            }
            Text(Address.pretty(url))
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(16)
        .frame(width: LinkCode.side + 64)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("QR code for \(Address.pretty(url))")
    }

    @MainActor
    static func show(_ url: URL, relativeTo rect: NSRect, of view: NSView, preferredEdge edge: NSRectEdge) {
        let host = NSHostingController(rootView: LinkCode(url: url))
        host.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = Motion.popovers
        popover.show(relativeTo: rect, of: view, preferredEdge: edge)
    }

    /// Adds QR Code to the picker's list, after the Mac's own. The picker
    /// keeps its delegate weakly, so one lives here.
    @MainActor static let offer = Offer()

    @MainActor final class Offer: NSObject, NSSharingServicePickerDelegate {
        var code: (() -> Void)?

        func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                                  proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
            guard items.contains(where: { $0 is URL }) else { return proposed }
            let image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil) ?? NSImage()
            let code = NSSharingService(title: "QR Code", image: image, alternateImage: nil) { [weak self] in
                // After the picker has gone, so the popover isn't shut with it.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.code?() } }
            }
            return proposed + [code]
        }
    }
}
