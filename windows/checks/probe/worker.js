// A page asks the worker who it is, and the worker answers as it sees it.
chrome.runtime.onMessage.addListener((message, sender, answer) => { answer({ tab: sender.tab ?? null }); });
