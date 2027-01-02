chrome.runtime.sendMessage("who").then((answer) => { document.documentElement.dataset.probe = JSON.stringify(answer); });
