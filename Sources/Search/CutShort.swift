import Foundation

/// A page whose connection dropped after it arrived (WebKit's didFail on a
/// load that has committed): it stays when it already shows something, as in
/// Safari and Chrome, and gives way to the failure when it is blank (see
/// Browser.fail).
enum CutShort {
    /// Run in Search's world on the page that was cut short: whether there is
    /// anything on it to see, words or a picture, video or frame. A box of no
    /// size isn't: a page that never drew often has a hidden sheet of icons
    /// or a tracking pixel in it. Nor is a PDF, whose viewer is there and
    /// draws nothing until the whole file has come.
    static let script = """
    (() => {
      if (document.contentType === 'application/pdf') return false;
      if ((document.body?.innerText ?? '').trim()) return true;
      const drawn = document.querySelectorAll('video, img, canvas, svg, iframe, frame, embed, object');
      return [...drawn].some((el) => {
        const box = el.getBoundingClientRect();
        return box.width > 1 && box.height > 1;
      });
    })()
    """

    /// The script's answer: only a plain yes keeps the page. One that can't
    /// be asked is covered, as before.
    static func keepsPage(_ answer: Any?) -> Bool { answer as? Bool == true }
}
