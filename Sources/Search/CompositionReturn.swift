import Foundation

// The Return that ends a word in an input method (Chinese, Japanese) says so.
//
// With Zhuyin, Pinyin or Kana the letters are underlined until Return picks
// the word. WebKit hands the page that Return as a keydown once the word is
// already in: `key` "Enter", `isComposing` false, and only `keyCode` 229 says
// the input method used it. Chrome's says `isComposing` true. Pages that ask
// `isComposing` alone, as Threads' and Bilibili's comment boxes do, took it
// for "send" and posted half a sentence. Safari does the same.
//
// So the page is given Chrome's answer. Nothing listens and nothing is kept
// back: the event is the page's as before, and an editor that goes by the
// first Return after a word, as ProseMirror does, still sees it. Any other
// key costs nothing, and answers as it always did.
enum CompositionReturn {
    /// Every frame, in the page's own world and ahead of its scripts, which
    /// ask this very property.
    static let script = """
    (function () {
      var proto = KeyboardEvent.prototype;
      var plain = Object.getOwnPropertyDescriptor(proto, 'isComposing');
      if (!plain || !plain.get || !plain.configurable) return;
      Object.defineProperty(proto, 'isComposing', {
        get: function () {
          return plain.get.call(this) || (this.keyCode === 229 && this.key === 'Enter');
        },
        enumerable: plain.enumerable, configurable: true
      });
    })();
    """
}
