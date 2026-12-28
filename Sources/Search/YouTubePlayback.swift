import Foundation

// A YouTube video that stands still after a mid-roll (upstream #2794).
//
// YouTube plays an ad and the video in the same element: when the ad ends it
// gives the element the video's stream, asks it to play, and only then seeks
// to where the video was. On macOS 27.3 WebKit can answer that order with a
// video that says it plays, has its data, and whose clock never moves. So a
// play asked for right after an ad waits here until the seek is over and
// there is something to show, and is then passed on: the same request, once.
// No restart, no seek, no pause of Search's own.
//
// Three seconds at most. Past that it is passed on as it was asked for, which
// is what happens without this script: a stream that never gets ready, or a
// player that waits to be playing before it asks for more, is never left with
// a play that doesn't come. WebKit refusing it, late as it is, reaches the
// page as any refusal does, and YouTube shows its play button.
//
// Only an element that played while YouTube's player said `ad-showing`, only
// for its next stream, and gone from it once that plays. The page can see the
// two functions while they are there; they carry no name of Search's
// and nothing to send. A pause from outside the page's world in those three
// seconds isn't seen: the video wasn't playing yet.
//
// Only from macOS 27: on 26.6 the same order stood still in 0 of 64 tries, so
// YouTube's player is left as it is there. Not a part of Shield: an ad that
// shows is most likely where Shield is off or paused.

enum YouTubePlayback {
    static var needed: Bool {
        if #available(macOS 27, *) { return true }
        // A test run can ask for it on any macOS.
        return Store.testing && Store.settings.bool(forKey: "test.youtubePlayback")
    }

    static func script(hosts: [String]) -> String {
        """
        (() => {
          'use strict';
          if (!\(YouTubeAds.hostList(hosts)).includes(location.hostname)) return;
          const restore = new WeakMap();
          document.addEventListener('playing', ({target: video}) => {
            if (!(video instanceof HTMLVideoElement)) return;
            restore.get(video)?.();
            if (!video.closest('.html5-video-player.ad-showing') || !video.currentSrc ||
                Object.hasOwn(video, 'play') || Object.hasOwn(video, 'pause') ||
                !Object.isExtensible(video)) return;

            // The player can still say ad-showing when it calls play on the
            // next source, so the ad is known by its address.
            const ad = video.currentSrc, {play, pause} = video;
            let pending;
            function request(...args) {
              if (this !== video || video.play !== request) return play.apply(this, args);
              const src = video.src;
              if (pending?.src === src) return pending.promise;
              pending?.cancel();
              if (src === ad || !src.startsWith('blob:') || video.srcObject ||
                  !video.paused || video.error || !video.isConnected || video.preload !== 'auto' ||
                  (video.readyState >= 3 && !video.seeking)) return play.apply(video, args);

              // canplay can precede seeked or follow it. A pause or a
              // different source must never leave a late play behind.
              const events = ['canplay', 'seeked', 'loadstart', 'emptied', 'error'];
              let resolve, reject;
              const promise = new Promise((ok, fail) => { resolve = ok; reject = fail; });
              const bound = setTimeout(() => { if (gone()) cancel(); else pass(); }, 3000);
              function finish() {
                pending = null;
                clearTimeout(bound);
                for (const name of events) video.removeEventListener(name, check);
              }
              function cancel() {
                finish();
                reject(new DOMException('Playback interrupted', 'AbortError'));
              }
              function pass() {
                finish();
                resolve(play.apply(video, args));
              }
              // It plays already, started by something else: the floating
              // window's button, a media key.
              function played() {
                finish();
                resolve();
              }
              function gone() {
                return video.src !== src || video.srcObject || video.error || !video.isConnected;
              }
              function check() {
                if (gone()) return cancel();
                if (video.currentSrc !== src || video.seeking || video.readyState < 3) return;
                pass();
              }
              pending = {src, promise, cancel, played};
              for (const name of events) video.addEventListener(name, check);
              return promise;
            }
            function stop(...args) {
              if (this === video) pending?.cancel();
              return pause.apply(this, args);
            }
            video.play = request;
            video.pause = stop;
            restore.set(video, () => {
              // The ad's own playing, told late: still waiting.
              if (pending && video.paused) return;
              pending?.played();
              if (video.play === request) delete video.play;
              if (video.pause === stop) delete video.pause;
              restore.delete(video);
            });
          }, true);
        })();
        """
    }
}
