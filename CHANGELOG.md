# Changelog

## 0.7.6

- Always Allow lets a coding agent in for good, so Lun asks about it once. It works for agents started from any app, such as T3 Code or Cursor, and lasts until you remove the agent in Settings › Coding agents. Allow Once lasts as long as that agent runs. An agent started straight from a shell or a script can only be allowed once.
- An agent's tab opens in the space it belongs in: the one signed in to the right account, the one your link rules name, or the one where you have the site open.
- An agent shows in the space it works in, with that space's icon and name. Your other spaces have one slim line that takes you there.
- Esc, ⌘W, ⌘T, ⌘L, another tab or another space all take you back from an agent's page, and so does Back at the top left. The folded sidebar comes out there too.
- An agent you have allowed can sign in with a password saved in Lun, without ever seeing it: only on the site it was saved for, only over https, and after Touch ID if you use it for passwords. An agent you allowed before this is asked about once more.
- An agent can download and attach files without you picking a folder first. They go in Lun Agents in your downloads.

## 0.7.5

- Move a space with its own sign-ins to another profile, or make it a new one: right-click the space and choose Move to Profile. Its tabs, pins, sign-ins and history come along, and Undo puts it back. A space that has synced with your other devices stays where it is.
- On macOS 27, pull a page down past its top to reload it.
- On macOS 27, find in page, saved passwords, Translate and dark pages reach parts of a page they couldn't see before, and Lun's own scripts no longer show in the Web Inspector.
- The old way to sync, through a folder in Dropbox or iCloud Drive, is gone for good. It has been off since 0.1.7. If you used it, your files are still there, and Settings › General says where.

## 0.7.4

- On an Intel Mac this brings everything since 0.7.0 at once. Importing from Arc finds your spaces again when it brought only an empty one, and Lun's little window keeps a video call with you.
- A pin kept in every space stays in front when you change space, instead of jumping to the tab you last had there.
- With Favorites on, a pinned square let go among your favourites becomes one, right where you let it go.
- With the tabs across the top, a pin dragged out of its folder stays where you let it go, also after a restart.
- Tab groups in the sidebar have a dot in their colour, so you can tell them from pin folders at a glance.
- New spaces and profiles say what each keeps to itself, so it is easier to pick the right one.
- ⌘W and the × close a tab in a group right away, like any other tab. ⇧⌘T brings it back into its group. To let the page go and keep the row, right-click the tab and choose Put to Sleep.
- In a new Lun, ⌘D bookmarks the page, as in other browsers, and ⇧⌘B still does too. If you already use Lun, your keys stay as they are: reset Add This Page in Settings › Shortcuts to change over.
- The ad blocking lists stay fresh: once a week Lun asks easylist.to for newer ones. Nothing about you is sent, but easylist.to sees your IP address, as any site does.
- After an update, What's New opens as a tab behind the one you're on, and a line at the foot of the window names the version.
- The icons of the spaces you aren't in keep a touch of their own colour.
- The flight of a download is shorter once you've seen it five times.

## 0.7.3

- Importing from Arc brings your spaces, pins, folders and open tabs when Arc's file has an empty space left ahead of them. For some, one empty space was all that came. Choose File › Import from Another Browser… to bring them over now.
- A very large Arc sidebar comes over too. One over 32 MB was passed by, as if Arc had no spaces.

## 0.7.2

- Leave the tab of a video call and the person you're talking to comes along in Lun's little window, with buttons for your microphone and camera. Closing the window doesn't hang up. Not in Zoom or Slack yet.
- Click or drag the line in the floating video to go to another place in it. The picture follows as you drag, with the time above the line.
- Force click a link to peek at it, just as Shift-click does. On text, a force click still looks the word up.
- Drag the empty part of a site's own header, such as YouTube's, to move the window when Lun has no bar above the page.

## 0.7.1

- With Block ads and trackers on, a click on a video player from another site no longer opens ad tabs or sends the page somewhere else. What was stopped is shown beside the tab's title, with Open if you wanted it.
- Vimium's find mode works: press / and type to find a word, Enter keeps it marked, and n and N go between the matches.
- Extensions hear at once when their popup, side panel or tab closes, so one like Proton Pass no longer goes on working as if it were still open.
- Copy buttons that answer a moment after the click, like the one in ChatGPT's link bubbles, work on macOS before 26.6.
- Links from Teams and Outlook that Microsoft has wrapped in Safe Links go to the space you chose for the site inside them.
- Pages and frames that send nothing back, as some of LinkedIn's do, no longer leave empty files in Downloads.
- With a proxy extension on, a page no longer fails now and then with a 502 because a local port was taken.
- In full screen, a click between the buttons in the address row no longer clicks the page beneath.

## 0.7.0

### New

- Pinch in on a page to see all your tabs: it shrinks into its card under your fingers. Spread them on the grid to go back. Maps and drawing boards keep their own pinch.
- Put pages one above the other in Split View: drag a tab to the top or bottom edge of a page, or right-click the divider and choose Rotate. Split View opens and closes in one smooth slide, and a pinned split can have a name of its own with Rename Split….
- Watch This…, in a page's right-click menu, tells you when that part of the page changes: a price, a date, a “sold out”. Lun looks every quarter of an hour while it runs.
- Mute a whole site: turn off Sound on its site card, and every tab on it stays silent. Clicking the speaker on a pinned square now only mutes it, without opening the pin.
- The player at the foot of the sidebar shows the song, artist and cover, with Previous and Next under the pointer, and no longer flashes as a video floats.
- Turn on Float Videos as You Scroll on a site's card, and the video you're watching follows in picture in picture when you scroll past it, and goes back into the page when you scroll up again.
- Copy Page as Markdown, in a tab's menu: the article, or just the words you selected. Pick several tabs to copy them all. Copy Link with Highlight marks the exact words you picked, even when they are on the page twice.
- Type “new doc”, “new sheet” or “new issue” in the address field to start one in the services you use. Paste several links there to open them all.
- A pinned Google Calendar or Outlook shows when your next meeting starts, and can join its call from the pin's menu.
- Lun is in Shortcuts and Spotlight: open a space, a new tab, a private window or a small window, or search your tabs.
- Export as PDF… and Whole Page in Capture take all of a mail, a statement or a web app, not just the part on screen. Frame in Capture sets your picture on the space's colour, with round corners and a shadow.
- Open a page, link or bookmark in another browser, and close duplicate tabs or group tabs by site, from their right-click menus.

### Ads and trackers

- Block ads and trackers now uses EasyList and EasyPrivacy, so far more ads, pop-ups and trackers are gone. The switch is the same, and you can still turn it off for one site in its card.
- YouTube videos start in a second or two with Shield on, where they could stand still for half a minute. An ad that gets past Shield is muted and plays at its own speed.

### Tabs, folders and spaces

- Drag a tab group anywhere among your tabs. A tab you pick up looks like its row, and glides back if you let go elsewhere. Hold a link or file over a tab or a folded group and it opens.
- A folder among your pinned tabs stays where you put it after a restart, in other windows and after bringing pins over from Arc. One that has already jumped needs to be put back once.
- New Space… is there before you turn Spaces on. Right-click a tab group and choose Keep as Folder to pin its pages in a folder.
- A new space can start with a copy of your sign-ins: signed in to most sites from the start, and signing out there leaves your other spaces as they are.
- The hidden sidebar stays out while a menu opened from it is open, and the first ⌘S says how to get the sidebar back. A small pill takes you to the tab you're on when you have scrolled away from it.
- Closing many tabs at once says how many went and that ⌘Z brings them back.
- Previous Visited Tab and Next Visited Tab go back and forward through the tabs you were on. Give them a key in Settings › Shortcuts. ⌃⇧↑ and ⌃⇧↓ move pins as well as tabs.
- When a link opens another app, such as Zoom or Figma, the page it leaves behind closes by itself. ⇧⌘T brings it back.
- With Lun behind another app, the window's red, yellow and green buttons no longer have grey over them as you point at them.
- The tabs under a coloured group no longer jump as you go to another space, one press of Escape puts ⌘T's empty field away, and Site Settings… works at once on a pin you just made in the column of icons. A page you stop the moment you've asked for it no longer looks as if it goes on loading.

### Peek, small windows and the side panel

- A peek grows out of its link and into its tab, and dims only the page. Each tab keeps its own, and its row shows the peek's icon until you come back to it. ⌘F works in a peek and inside Claude artifacts, ⌘← and ⌘→ move the caret in a peek's text boxes, and a link's right-click menu has Peek at Link.
- A link opened in a small window leaves you in the app you were in, also over one in full screen.
- The side panel slides in and out with the page moving along beside it. It keeps its site for half an hour after you close it, and View › Side Panel lists the last five sites you put there, instead of four fixed ones.

### History, Archive and reading

- Lun keeps a year of your history instead of the last 2,000 pages, and brings over a year from your old browser.
- In History, ⌘-click opens a page behind the list, a tick or ⇧-click chooses several to open, copy or remove at once, and a right-click can forget everything from a site.
- The Archive has every tab you close and every group you put away: search it in the Library or under History › Archive.
- Reading Mode is in the site card, and you can choose the text size, serif or sans, and a warm paper background from the corner of the article. Code examples keep all their lines.
- Feeds and JSON are easier to read: they fold, follow light and dark, and their addresses are links.

### Movement and touch

- Swiping back feels like it should: the page leans with your fingers, the ring closes exactly where letting go takes you back, and Lun answers the moment you let go.
- Hold ⌘ and turn a mouse wheel to zoom a page. Maps and editors that zoom themselves keep it. Tapping twice with two fingers now eases into the column under them and back.
- Flick the floating video and it leaves at the speed of your fingers. Lay two fingers on it on its way to catch it.
- The trackpad taps when you carry a tab past another and when the sidebar turns to icons. The sidebar's edge gives a little when you pull it past its widest or narrowest, and springs back.
- The loading line keeps moving while a slow site thinks, and is gone as soon as you can read the page. A page or a peek that takes its time waits with a soft glow in your space's colour, not a blank sheet.
- The find bar slides in and fades out, ⌃Tab's cover fades, and buttons give under the press. Tab numbers no longer flash when you press a shortcut such as ⌘C.

### Faster and lighter

- Lun is 18% smaller to download, with the longer ad and tracker lists in it.
- Lun never lets all its pages together take more than about half of the Mac's memory: past that, the page you used longest ago goes to sleep. Pages with sound, calls, downloads or something typed are left alone. A tab's right-click menu says how much memory it holds.
- Scrolling long, complex pages costs less: on a Wikipedia article the page uses less than half the processor time it did. Pages with many frames and many ads are lighter too.
- Picking a tab, scrolling a long tab list and clearing history are quicker, most of all with many tabs.
- Changing a video's speed no longer freezes the picture.
- Lun lets go of closed tabs and closed Developer Tools at once, instead of holding on to a little of each until you quit.
- A tab that wakes keeps all its sites had stored for it, and no longer goes blank for a moment as its page appears. Long feeds wake where you left them.

### Nothing lost

- Lun keeps copies of your spaces, pins and tabs from the last 14 days, and goes back to the newest one if a file is damaged. A space you deleted can be brought back for a week with File › Bring Back a Space.
- Windows you close can be brought back after you quit, with ⇧⌘T or from History › Recently Closed. Close Other Tabs is undone in one step.
- Lun tells you when it can't save because the disk is full, asks before you quit with something unsaved, and saves it all once there is room.
- Restart to Update asks first when a download is coming in or private tabs are open, and can wait for the download. The bold “Restart” waits until your call is over.
- Lun asks before downloading a file you already have. Two downloads with the same name no longer stop each other, and hidden characters in a file's name are shown.
- With Sync with iCloud on, a pin or a folder made on one Mac while it was offline is no longer lost when another Mac changes its pins. A list that has lost several spaces deletes none, and data you delete from iCloud is not put back by another Mac.
- If Lun closes unexpectedly, it offers you the report next time you open it, shown in full and sent only if you send it. Send Feedback can write an email, so you don't need a GitHub account, and Help › Report a Slow Page measures a page that is slow.

### Sign-ins and websites

- Sites such as Google no longer sign you out because Lun sent an old cookie beside a new one, and Google Sheets no longer shows an error after every cell on macOS 26 with Safari 27 installed.
- Saved logins are offered on Norwegian, Danish and Swedish sign-in pages. Lun can remember the name and password of a site that asks before it shows anything, such as a staging server or a router.
- The certificate warning says what is wrong with the certificate and lets you look at it. A page's alert, sign-in or certificate question goes when its tab is closed.
- In a space with its own proxy, live folders, icons and extensions' requests go through it too.
- A call's page stays awake while you are in another tab, so your picture shouldn't freeze for the others. With the tabs across the top, closing another tab no longer pulls a playing video out of its page.
- Text you typed in more kinds of boxes keeps its tab awake, and turning the blocker off on a site asks before it reloads a half-filled form.
- Select an address on a page and right-click to go to it. The address field forgives a typo in words with æ, ø, å or é, and Return that picks a word in Chinese or Japanese no longer sends the message.

### Extensions

- An extension that stops, as 1Password could, comes back by itself instead of staying blank until you restart Lun. One whose helper app stops answering no longer freezes the window, and one that can't start no longer slows Lun down.
- Extensions keep the extra permissions you gave them after a relaunch, are ready sooner when you open Lun, and can no longer turn each other off without a press from you.
- React Developer Tools no longer makes Lun's memory grow while tabs sit open, and Settings › Extensions says when an extension holds a lot of memory.
- Proton Pass's popup is no longer blank when you open it after a while, and Bitwarden's opens with its full layout. Extensions that save files, such as SingleFile, are no longer told that a finished download failed.
- An extension's window opens at its button again after you move the tabs.

### Coming from another browser

- The welcome brings over Arc's, Dia's and Zen's spaces and pins, with their folders and open tabs. Arc's Boosts come over too: colours, fonts, sizes, CSS and what they hide, but no scripts. Do this before you delete Arc.
- Import from Another Browser… takes “Arc Data Export.md” and other Markdown lists of links. When you bring your history over, Lun offers to pin the sites you use most.
- Try Lun as your default browser for a week. Lun remembers the one you had, and asks once if you want it back.
- Set Up Like Arc also shows the same tabs in every window of a space.

### Easier to see and hear

- VoiceOver says what each tab is and what state it's in, and can close, pin and mute tabs and fold groups.
- With Increase Contrast on in System Settings, text, lines and switches are clearer all through Lun. Tabs in the sidebar get larger with a larger text size, and with Reduce Motion on, the sidebar fades in and out instead of vanishing.
- Put-away tabs, Reading Mode's captions and red buttons such as Delete are easier to read. In dark mode, Lun offers once to darken a page that stays white. A site's icon that has a dark version no longer stays black on a dark sidebar.

### Menus and Settings

- The menu bar and a tab's right-click menu are shorter: Split View, Boost, Developer and Export have menus of their own, and a tab's menu has Reload, Add to Bookmarks and each command's key. The Dock icon's menu opens a private window.
- Menus and Settings use one name for each thing: Import from Another Browser…, Put to Sleep, Archive Group, Hide Sidebar, and Small Window for Little Lun. The old words still find them.

### Coding agents

- Ask your coding agent to tidy your tabs: it suggests groups, names and what to archive, Lun shows you the plan, and one ⌘Z within ten minutes puts everything back.
- Pages a coding agent opens in the background run in WebKit's hardened mode, on macOS 26.5 and later. An agent can no longer run scripts in a window that its signed-in tab opened.
- On sites you chose to be asked about, a form an agent sends in any way waits for you, also one sent by a link or a script. An agent's click on Send works on forms that redraw the button as you leave a field.
- The switch “Let a script drive Lun” is gone from Settings. Coding agents work as before.

## 0.6.14

- Write notes on a page for your coding agent. Click something, write what you want of it, and do the same for as many things as you like. Your agent gets them all with your next message, each with its source file and styles. Start from the right-click menu, the line under a page in Developer Mode, or ⌃⌥⌘N. With no agent connected, Copy puts them on the clipboard. Not in private windows.
- Compare the site you're building with how it looked before your agent changed it. Once the page looks different, Compare shows in the line under it: drag the divider between before and after.
- Agents work faster in Lun. A click is answered when the page is done, not after a fixed wait, and a screenshot takes a fraction of the time. An agent is told what each step changed, and can fill a whole form in one step.
- When an agent asks before it submits a form, the question is beside the button it's about and lists what will be sent. A password is only said to be filled in, never shown.
- An agent's pages in the sidebar line up with your own tabs, and a page you take over from an agent fills the window. What the agent asked you to do stays in view until you hand the page back.
- Developer Mode and an agent share one line under the page, in the space's colour, so the page no longer gets shorter when an agent connects.
- If you use the Claude Code plugin, update it with `claude plugin marketplace update lun && claude plugin update lun@lun` to teach Claude the new steps.

## 0.6.13

- A video you paused keeps the Play/Pause key through a short switch to another app. It used to lose the key the moment you left Lun, once it had been paused for ten seconds, and coming back didn't return it, so the key could open Apple Music. Now it lets go after ten seconds in another app. Until then, Play/Pause there still plays your video, unless that app has started playing something.
- On a site in Developer Mode, the hammer in the line under the page opens what ⌥⌘I opens: Developer Tools if you've installed them, otherwise Web Inspector. View › Web Inspector still opens Web Inspector.
- Web Inspector no longer comes back for a moment by itself when Developer Tools opens in its place. If you have Developer Tools installed, update them to 1.4 in Settings to get this.
- On a site on this Mac, Web Inspector is no longer closed and opened again by the line under the page. The line shows no counts while Web Inspector is open.

## 0.6.12

- Words typed in the address field stay where you typed them. An empty tab keeps its words in Split View and when you change space, ⌘K's words no longer stay behind in the tab under it, and words typed in ⌘T over a private page never come back over a regular one.
- What you pick in the address field opens where you'd expect. With ⌘L over a peek, a suggestion you click opens in the peek, not in the page under it. With a site picked in ⌘T, ⌘Return opens in front. A site picked in one field is no longer used by another, and a Lun page picked in ⌘K, such as History, opens in a tab of its own.
- ⌘T's or ⌘K's field no longer follows you to a space with an empty tab, and pressing ⌘K twice and then T with ⌘ held no longer opens an empty tab by itself.
- A click on a bookmark in the sidebar goes to the tab already open on its address in this space, and opens one only when there is none. ⌘-click, the bookmarks bar and the Bookmarks menu still open another tab.
- Toggle Dark Mode switches Lun between light and dark: in the View menu, in the address field when you type "dark" or "theme", or on a key you give it in Settings › Shortcuts.
- With Peek into folded folders on, going from one folder straight to the next shows the second one's tabs too.
- With Sync with iCloud on, bookmarks from another device are merged with yours one by one, where the latest list used to replace yours. A list that has lost half its bookmarks or more, and at least three, deletes nothing. Before sync deletes any bookmarks, Lun keeps the list in a file that Bring Things Over › File… reads. The iPhone app doesn't merge this way yet, so it can still overwrite a bookmark you just added on the Mac.

## 0.6.11

- A download that failed at once can be resumed, or retried under its own name. Resume said the file had changed, and Retry left the failed file beside a second one. On any drive, exFAT and FAT ones included.
- With Ask where to save on, a download whose server hung up while you chose a folder is asked for once more by itself, to the folder you picked. It used to fail with about 1 MB saved.
- Text you write or copy on a site darkened with Darken This Site keeps the site's own colours. Joining two lines, making a list or pasting could leave Lun's light grey in it, hard to read in an email on a white page.
- Pictures copied from a darkened site are no longer turned over where you paste them.

## 0.6.10

- Page makes room for the sidebar, in Settings › Appearance › Tabs: the sidebar at the window's edge comes out beside the page, and the page moves along with it. Off until you turn it on.
- After an update, what's new opens by itself in a new tab, on lunbrowser.com/changelog, instead of a card over the window. Once per version, and only when the page has it.
- What's New… in the Lun menu, About and Settings › About open the same page, and Lun no longer carries the card's paintings.

## 0.6.9

- The address bar above the page can take the page's colour, bookmarks bar included, so a dark page has a dark bar: Settings › Appearance › Address bar › In the page's colour. Off until you turn it on.
- The sidebar at the window's edge comes out over the page again, instead of moving the page over.
- 1Password and other password managers unlock and open their menu in a page you've taken over from an agent, and unlock and fill in a peek and in a small window, as they do in a tab.
- Two agents with the same name are told apart by a number, and allowing one to submit a form never lets the other's through.
- In full screen, the tab bar hidden with ⌘S comes back when you point at the top edge, and stays while you cross the menu bar to reach it.
- With bookmarks in the sidebar, a long list scrolls together with your tabs instead of pushing them out of reach.
- Glass has a Dark layer for dark windows, in the space's Colour…: black under the colour, from 0 to 100%, so titles read over a bright desktop. Off until you turn it up.
- The welcome shows where you are, counts what it brings over as it arrives, and has larger drawings of the two ways to hold your tabs.

## 0.6.8

- With the sidebar put away, pointing at the window's edge brings it out beside the page, which moves over to make room, on the same slide as ⌘S, and ⌘S then keeps it where it is. The floating card and its shadow are gone. The sidebar stays out while a mouse button is held down. Tabs across the top still come out over the page.
- A live tab Claude works in, signed in as you, has your extensions. Take the page over and your saved logins come up in it, filled when you pick one, and an extension's own menu can open there; hand the page back and they go.

## 0.6.7

- A pinned Split View can be kept in every space, as a single pin can: Keep in Every Space in its pin's menu. Every space shows the same split, in the same order and with the same pane sizes, and resizing it in one space resizes it in the others. Only in This Space takes both pages back. With Favorites on it isn't offered, since a favourite holds one page.
- Settings opened as a tab has a wider column on a large window, so a row's description fits beside its control.

## 0.6.6

- Each profile has its own extensions, with their own settings and data: 1Password can show your personal vaults in one profile and your work vaults in another. The first time this version opens, each profile gets the extensions it had, signed out; a profile made after that starts with none, and deleting a profile removes its extensions.
- A website in the side panel is spared ads and trackers as a tab is: Shield's list, a site where blocking is paused, YouTube's ads, the elements you hid and Refuse cookie banners all apply there too.
- pCloud Pass fills the login you pick from its list. Lun passed on its request in a form WebKit turned down.

## 0.6.5

- Each space can send its pages through a proxy of its own: Proxy in the space's menu, with No Proxy and Custom Proxy…. If that proxy can't be reached, the space's pages fail rather than going around it; this Mac and .local names stay direct. The proxy and its password stay on this Mac, in the keychain, and aren't synced.
- A click on a page's button may open another site in a new tab again; the pop-under blocker refused it. It still refuses on a page with a video, and for a button that covers half the page or more. A pop-up it refuses now says so at the foot of the window, with Open.
- Sound plays on sites that copy one player's mute to the others, such as csgoskins.gg. Lun quietly mutes a paused player to hand the media keys back to Music, and the page no longer sees it.
- A name typed without http:// whose site has no https goes to http:// instead of stopping at "The connection isn't secure".
- In Developer Mode, an https site's card has Reach Servers on This Mac, off until you turn it on: the site's pages may then fetch from servers on this Mac, under CORS and without cookies.
- A video floats in Picture in Picture when its window is moved off the screen, as window managers such as AeroSpace do to hide one.

## 0.6.4

- 1Password's extension no longer crashes its worker on the desktop app's first message and starts it again every second, on macOS before 26.6. Every extension's port now hands WebKit one listener per event, as Chrome calls them.
- A website in the side panel wears its site's Boost, its colour and Darken This Site, as it does in a tab, and takes changes to them at once.
- An extension removed and installed again keeps what it stores after a launch. If clearing the old copy's data hadn't finished, Lun cleared the new one's at every launch.
- Lun finds the apps an extension talks to (such as Bitwarden's desktop app for unlocking with Touch ID) when only Chrome Beta, Dev or Canary, Edge Beta, Dev or Canary, Brave Beta or Nightly, Helium or Arbalete is installed beside it.

## 0.6.3

- The address field at the top of the sidebar says the page's name after its site, dimmed, as in "cabin.example · Ferry times". It makes room for the name where the buttons that show under the pointer would be, and leaves it out when even the site is cut short. Under the pointer it shows the path, and a click the whole address, as before.
- With new tabs in a floating field, closing the last tab or putting down the last pin leaves only the field in the middle of the window, without a New Tab row of its own in the sidebar.
- In Little Lun, ⇧⌘O opens the menu of spaces beside Open in, with the one the page goes to ticked.
- Fill, Zoom, tiling and full screen ask less of your Mac with many tabs open: the window no longer rebuilds all of itself at each step of a resize.
- With dark pages on, ⇧⌘D or the Boost's Dark taken back on a site that is dark by itself lets the page go again, instead of leaving it darkened.

## 0.6.2

- On a site you darken, what the page embeds from other sites, such as comments or a form, goes dark with it. It could stay light before: in a light window, and on macOS 27.3 in a dark one too.
- Zotero Connector from the Chrome Web Store saves an article as one, with its title, authors, journal and PDF, instead of as a bare web page.
- With Save downloads to set to Ask each time, the save panel opens in the folder you last saved to, also after a relaunch. If that folder is gone it opens in the downloads folder, and private windows leave nothing behind.

## 0.6.1

- Each space's button under the column shows its icon instead of a dot. The one on screen wears its colour, on a wash of it, and the others are grey. The colour follows your fingers along a swipe.
- Keys and menu items for the page act on a small window's own page while it is in front. ⇧⌘W closes the small window, where it closed the browser window behind it with all its tabs, and Paste and Go, Copy Clean Link, Reading Mode, Add This Page, Stop Sound and Darken This Site no longer reach that window's tab.
- ⇧⌘V while you type in a small window pastes without formatting.
- Moving tabs to another window, from the menu or by dragging, asks first when a half-filled form would be lost, once for all of them. Cancel leaves every tab where it was.

## 0.6.0

- Swipe past the first space and the Library comes in as a page of the column, following your fingers. The same swipe back puts it away, and its button slides it in from any space.
- The row under the column is the Library, the spaces and a +, which makes a new space, folder or tab. Bookmarks are a tab in the Library, and a file coming in shows on the Library's button.
- ⌘S moves the page along with the sidebar, where it stood still and snapped into place at the end.
- Hold ⌥ while you drop a tab or a tab group to copy it there; the original stays where it was.
- ⌘Z right after a split takes it apart again with every tab still open, and right after the divider is dragged it puts the sizes back.
- Drag a page's address into a Finder folder to save it as a .webloc named after the page.
- The address field shows blåbær.no as it is written, not as xn--blbr-roah.no. A name that could pass for another site's keeps the xn-- form.
- Import from Brave reads the bookmarks Brave uses now, which it keeps encrypted, not the old file it leaves behind. macOS asks for Brave's key once, for these and the passwords together.
- Google's voice search and other sites' dictation can ask to listen, where they were turned down at once.
- Developer Tools is one package. Lite is gone: all it had was in Full already, and a Lite you have stays until you remove it. The first time you download it, Lun offers to let Claude Code and Codex use Lun and adds itself to them.
- On a Liquid Glass column, a split's outline and the quiet text in split tabs and the address line let through what is behind them.

## 0.5.3

- The accounts under a sign-in's name field narrow as you type, as in Safari, whatever the case or accents. Picking one replaces what you had typed. A password field is never read.
- An extension can keep a key it can't export in its own database, so one that guards its sign-in that way can stay signed in.
- Bitwarden's large script no longer piles up in open tabs each time the extension wakes.
- uBlock Origin Lite can use more of its regex rules: 163 of the 265 in its default lists, up from 129.
- Video Speed Controller, and other extensions that work inside the page itself, work on a video added after the page loaded.
- An extension's download keeps the name it asked for when the site redirects it, and the name of one that failed no longer ends up on your own later download.
- Long-open pages let go of fields and boxes they have replaced, and a woken tab's saved storage leaves memory once the page has it back.

## 0.5.2

- ⌘Q and Quit Lun ask before closing the browser, so a stray ⌘Q doesn't quit.
- Reload brings back a page that has stopped answering: Lun ends it and loads it afresh. On a page you haven't touched since it stopped, it takes a second ⌘R.
- A page that crashes in a peek loads again, or offers Try Again when it keeps crashing, and so does one in a small window or another space.
- An alert from a tab behind, such as a calendar's reminder, no longer freezes a call in a tab opened from it. The message shows when you go to its tab.
- Closing a space's last, empty tab keeps the window and your other spaces. ⇧⌘W closes the window.
- ⌘T brings a minimised window back from the Dock.
- A PDF opened in a tab behind fits the window when you go to it.
- Printing leaves the layout to macOS and the print dialog, and no longer changes the print settings for the next page.
- A damaged extension file or source map is refused instead of quitting Lun. Developer Tools Full 1.2 has the fix too.
- The new tab's field keeps its card in a dark window on a space with no colour.

## 0.5.1

- The Library, from the button at the foot of the column, gathers pictures and videos, downloads and archived tabs in one card over the column, with a search field. A file opens with a click or drags out; an archived tab comes back in the current space.
- Keep no history, in Clear History in Settings and on the History page, stops Lun recording the pages you visit, address-field suggestions from them and the tabs it archives, while cookies and sign-ins stay. History already kept stays until you clear it.
- Boost's Code has Every Site next to This Site: CSS there applies on every site, before each site's own, and Open File… reads it from a .css file. A site with Boost off gets none of it.
- `open -n -g -a Lun --args --profile NAME <url>` opens the link in that profile of the running Lun, without bringing Lun forward. A profile Lun doesn't have is an error, and nothing opens.

## 0.5.0

- Put Group Away, in a tab group's menu, takes the group and its tabs out of the column and lets their pages go. Put-Away Groups, in the column's menu and the History menu, brings one back, kept across relaunches.
- Move Folder to Space, in a pinned folder's menu, takes the folder with the folders and pins in it to another space. Dropping a folder's heading on a space's button does the same.
- Dragging a tab group by its heading shows a line where it will land, and the last tab in a coloured group has room under it.
- A three-finger tap on a tab closes it, as the middle button does, when the trackpad's Look Up is set to a three-finger tap.
- Manage Profiles…, under New Profile… in the Profile menus, opens Settings at Profiles, and Find a setting finds Rename and Delete.
- ⌘K goes to a site's own ⌘K menu first, like ⌘F; press it again for Search Tabs.
- The floating new tab field sits in the middle of the page, and in a dark window it wears a hint of the space's colour.

## 0.4.11

- Sign-in suggestions appear in a sign-in frame from the same site, such as the one on App Store Connect, and picking an account fills that frame only.
- An extension manager can turn other extensions on and off from its popup, and the change is kept.
- Developer Tools Full reads large source maps without stalling Lun, and a large map fetched from its server loads.

## 0.4.10

- A video in an embedded player (a YouTube or Vimeo embed on another site) or inside a shadow root floats with ⇧⌘P, and on its own when you leave the tab.
- Moving to another Lun window floats the video too, not only another tab, and it lands again when you come back.
- When a page refuses macOS picture in picture, the video goes to Lun's own floating window instead of staying behind.
- A Discord video floats on its own, not with the whole page around it.
- YouTube's sponsored products, promoted videos and banner ads are hidden, without blocking anything YouTube checks for.

## 0.4.9

- A fix for Lun quitting on macOS 26 when its window was resized while something in it moved.
- A page out of sight that holds more than a twelfth of the Mac's memory sleeps after five minutes, not the wait chosen in Settings. While macOS says memory is short, every tab out of sight sleeps sooner, the heaviest first.
- On macOS 26, Lun lets macOS offer codes from Messages and Mail in a page's fields again.
- With the pointer on a tab's ×, a key shows under it and the rest of the tab steps back, so you see what is about to close.
- With tabs as icons only, every tab has its × on hover, not only the one you're on.
- The Liquid Glass under the tab you're on settles into place instead of travelling past the tabs between.
- Resting the pointer on a tab or pin no longer opens a picture of its page.
- Blank tabs and Lun's own pages lie on a deeper ground with a hint of the space's colour.
- Back, forward and reload are larger.
- A bookmark menu stays open when you ⌘-click a bookmark, so you can open several.
- Show Back History and Show Forward History are commands, and can have keys of their own in Settings › Shortcuts.
- In a new Lun, ⌘T raises the floating field over the page. A Lun already in use keeps its ⌘T.
- Darken Pages That Stay Light works in Peek and Little Lun the first time you see a site.
- An extension's redirect with an optional part in its pattern goes to the right address.
- Webflow staging sites (name.webflow.io) are in Developer Mode by themselves, and the line over the developer footer follows the page's corners.
- A coding agent that comes back to a page it left signed in as you gets that tab again, not a second copy.

## 0.4.8

- A pin or tab wears only its own account's unread count. An icon a page changes stays with the profile or space it was drawn for.
- Save Page As… on a PDF saves the PDF, and so does the `pdf` tool agents use, every page of it.
- Return on an address finished in grey opens the address its row shows, www and port included.
- Swiping to a space with no tabs shows its empty page on the way in, not the old page until it lands.
- In a narrow window an empty tab's field stays off the sidebar.
- With the address above the page, hiding the sidebar leaves the bookmarks bar under the address row.
- The floating video follows the pointer from one display to the next, instead of stopping at the edge.
- Closing the last window puts its tabs to sleep one at a time, so they no longer take hundreds of megabytes first.
- A file of profiles, windows, Boosts or hidden elements Lun can't read is set aside, never written over.

## 0.4.7

- Little Lun no longer stays white: a page that stopped comes back, a link to a file says its name and where it went, and a link for another app says if no app opens it. A link opened from a page tells the site where it came from, as some need.
- Camera, microphone, location, screen and cookie questions in Little Lun come up over its own page, and a blocked pop-up is said there.
- Unsubscribe and newsletter links keep the ID that says who you are, so the site knows whom to unsubscribe. Private tabs still remove click IDs, and Copy Clean Link still strips them.
- Links with `|`, `[` or a space at the end open as they were written, also when middle-clicked, pasted or imported.
- With tabs picked by ⌘- or ⇧-click, Copy Address copies all their addresses, one to a line.
- With the address above the page, hiding the sidebar leaves the window's buttons at the start of that row.
- Export as PDF on a PDF saves the whole file.
- Clear History clears Recently Closed over the same time.
- An extension that runs on some sites runs once on each page, not twice. One that signs in from a panel inside a page can read its account.
- An extension list Lun can't read is set aside, never written over.
- An extension asking for a key WebKit refuses, such as ⌘;, no longer quits Lun.
- A page logging a very large number no longer quits Lun with Developer Tools open.

## 0.4.6

- A fix for Lun stopping at launch on macOS 14 Sonoma, in 0.3.5 to 0.4.5. A Lun that doesn't open can't update itself: download this version by hand.
- ⌘Return in ⌘T's floating field opens exactly what the field says, in a new tab in front. Return takes the top suggestion, as before.
- ⇧⌘B in ⌘T's field bookmarks the address in the field, not the page behind it.
- Google Meet's mini window has a Back to tab button at the right of its title bar.
- Vimium's yy copies the page's address. An extension's own page can put text on the clipboard just after a key or a click.
- Backpack's Connect is answered on Solana sites instead of staying on "Connecting…".
- Tab numbers stay out of screenshots: they hide while ⇧⌘ is held.
- A Mac that had Start with a fresh window on keeps the tab groups in every window when it updates from before 0.1.7.

## 0.4.5

- Resting the pointer on the downloads button brings in the downloads card, as Arc's shelf did. A click still opens and closes it.
- File › Export History… saves a profile's history as Safari's history file, and Bring Things Over reads it back. Private tabs never go in; names and passwords in addresses are left out.
- A + after the last space button at the foot of the column makes a new space.
- With nothing typed, ⌘T's floating field starts with New Tab, already picked, so Return opens a blank tab.
- Reopen Closed Tab is in the column's right-click menu, and the empty run after the tabs across the top has a menu with it.
- View › Clear Site Data and Reload clears the site in front and loads it again. Give it a key in Settings › Shortcuts.
- Spaces can be put in order from Settings › Tabs & Spaces › Spaces and profiles.
- Pin folders open and fold with their pins sliding under the heading, from a click or the menu.
- LastPass's popup stays signed in.
- Watching an agent's page no longer leaves your tab looking picked; a click on it goes straight back.

## 0.4.4

- Thousands of pinned tabs, as a big Arc import brings, no longer hold Lun up: switching to a space of 3,600 pins takes under a second instead of 17, the import itself under one instead of nine, and Lun uses a fifth of the memory.
- With tabs picked by ⌘- or ⇧-click, Reload Page reloads each of them in place. Asleep ones load fresh when shown.
- A Google Sheet darkened with ⇧⌘D takes edits again instead of saying "An error occurred".
- Claude in Chrome's tab group no longer vanishes right after it's made: a tab group now names its own window.
- A tab a script opens signs in as its own window's space, not as the window last in front, which could be another profile's.
- Swiping to a space on an empty tab with a Home theme no longer flashes grey for a frame as it lands.
- Renaming a site on the new tab page no longer changes its address (a trailing slash was dropped).

## 0.4.3

- The Claude Code line in Settings › General installs Lun's plugin, so every project has Lun, with its skill and dev server context. A copy of Lun outside Applications gets `claude mcp add --scope user` instead.
- While Let coding agents use Lun is off, and you never turned it off yourself, an agent can ask to use Lun: Allow turns the setting on. After a Don't Allow, Stop Asking keeps them from asking again.
- Agents that call at once open one Lun, and a call made while Lun is starting waits for it instead of failing.
- Dragging a pinned, foldered, grouped or top row is smooth, and a row lands where its gap shows.
- ⌘S holds the page still while the column slides.
- Bookmarks › Bookmark All Tabs… saves the window's pages as a folder, in the column's order.
- Panning a canvas such as Claude Design with two fingers no longer brings up the swipe-back disc.
- A tab you renamed in Arc keeps its name when its space is imported.
- An extension's popup, such as Proton Pass's, no longer gets an empty answer when its worker was lost: the message is sent again once the worker is back.
- In a narrow window the floating new tab field stays off the column, centred on the page.
- The page card's corners nest inside the window's.
- What's New's "And more" chips stay inside the card.

## 0.4.2

- Typing in the new tab field no longer picks a site you misspelled: "smootify" searches for Smootify instead of going to Spotify.
- An open tab is picked as you type only when its name or address starts with what you typed; one with the words further in is listed, not picked.
- An agent's page no longer shows up in a window over your work.
- With Clear keeps the tab you're on, Clear also keeps the tabs you picked with ⌘- or ⇧-click.

## 0.4.1

- An extension with a page open, such as Tampermonkey with its offscreen page or any extension's settings tab, no longer makes its process grow by gigabytes over a few hours.
- VisitMark, and other extensions that save when their popup closes, now keep the colour or setting you picked.
- Vimium C's link hints and keys work on pages again, and Vimium's F opens the link in a new tab.
- Proton VPN's popup gets past "allow VPN permissions" to its sign-in.
- In Google Docs, Edit › Paste without formatting works, and with it Paste from Markdown.
- Gmail pinned in several profiles shows each profile's own unread count.
- A renamed tab comes back from ⇧⌘T with its name.
- Tabs › Add Page to Split View can have a shortcut of its own in Settings › Shortcuts.
- An empty space shows its New Tab row while it slides in, not a second after.
- Picking a tab is quicker when there are thousands of them.
- A coding agent's bar sits right under the title bar.

## 0.4.0

- A coding agent's pages open in your own window when you pick them under its card, with Take Over and Hand Back on one bar. The separate Agent Lab window and Keep Open are gone; what Keep Open kept is now the "Lab" profile.
- Allowing a coding agent is remembered, so it isn't asked again. Don't Allow asks again next time, with a link to turn coding agents off. The question is shorter, with its options under More…, and the folder box responds at once.
- When an agent needs you while you're elsewhere, a silent notification and a count on Lun's Dock icon say so, without macOS asking whether Lun may notify. Asking you to take over a page is an offer you accept with Take Over.
- An agent's card, pill and icon are smaller and quieter, list the pages it opened, and stay for as long as it is connected.
- What an agent does is said in plain words ("Clicking “Sign in”"), and your own dev tab shows a slim line with what it is doing and Stop.
- When an agent is done, a small check mark says so and opens a short written summary of what it did.
- An agent's Submit? question can be answered over your own tab, its element picker says the agent asks and has Cancel, and Settings › Privacy › Show Sites… lists the sites where agents ask before submitting.
- Coding agent settings have their own heading on the General page, list each app once, and ask before turning off, forgetting an agent or deleting its profile.
- File › Stop Agent says what it stops, and Send to Agent says when the agent gets it.
- Developer Mode's line under a page is quieter, and the address field's dev mark sits at the field's end, stepping aside under the pointer.

## 0.3.11

- Settings › Browsing › Auto-play offers Safari's three choices: Allow All Auto-Play, Stop Media with Sound or Never Auto-Play.
- Tabs across the top now switch the moment you press, not when you let go.
- Dragging a tab down the sidebar is smoother: the other tabs make room for it without being rearranged until you let go.
- A site in Developer Mode is marked with a small code symbol in the address field instead of a "dev" pill, so the address keeps its room.
- The Agent Lab no longer comes in front of your windows on its own, on a second display or when an agent asks you something; Window › Agent Lab brings it forward.

## 0.3.10

- With The field in the middle of the window on, you can type into a new tab's field right after ⌘T without clicking it first.
- A link or redirect to a site you made a Safari web app for opens in Lun instead of opening that web app.
- Arc spaces you import keep their pinned pages before and between folders, the way Arc shows them, and each page lands in the folder Arc has it in.

## 0.3.9

- Switching through spaces with no tabs no longer leaves an empty new tab behind in each one.

## 0.3.8

- A click on blank space or a video no longer opens an ad for another site in a new tab; it shows as a blocked pop-up you can still open.
- The question before a site opens an app has an Always allow box, so a meeting link can open Zoom or Teams without asking every time. Settings › Privacy › Show Sites lists them.
- Bookmarks › New Bookmark… saves an address you aren't on, in the folder you pick; it's also on the bookmarks bar's and a folder's right-click menu and the Bookmarks page.
- With several coding agents connected, each has its own Stop, and the question has Don't Allow All to turn away every agent waiting at once.
- A coding agent's question says where it will work: this window, and which space and profile.

## 0.3.7

- With Shield on, YouTube videos opened from search or beside another video no longer sit black with a spinner before they start.
- An extension set to run on some sites no longer makes Lun's own process grow by gigabytes; its scripts now run once per page instead of once per overlapping site pattern.
- With folder sync on, Lun no longer stutters for a moment after each change while it syncs.
- With Glass on, the ⌘L and ⌘K field, its suggestions and the ⌃Tab switcher are glass too, Liquid or frosted as Glass › Style has it.
- In full screen, with the address bar above the page and the column's fold button off, the column no longer keeps an empty row above the pins.

## 0.3.6

- iCloud.com no longer signs you out a second after signing in when a Hide My Email extension is installed.
- Lun no longer quits on macOS 15 while opening, closing or switching tabs.
- Switching to a space with many tabs or pins no longer hangs for seconds when extensions are installed.
- Extensions you've allowed to use the microphone or camera no longer ask for it again every time their popup opens.
- The floating video no longer slides off the screen when dragged to an edge: it stops just inside and springs back if pulled further.
- Pinned extensions no longer disappear when the column shows icons only.
- With Start with a fresh window on, reopening a window after closing the last one now starts fresh, as a new launch does.
- Esc on an empty New Tab no longer opens a pin you closed when it's the only tab open.
- ⌘Return while typing in a tab's address now opens the result in a new tab, as it does in the ⌘L field.
- With Downloads set to open in the side panel, pressing ⇧⌘J again now closes it.
- Searching shortcuts in Settings now also matches the menu name, so "bookmark" finds Add This Page.
- The page's rounded corners no longer turn square while the floating address field is open over it.
- The Liquid Glass tab no longer has a pixel clipped off its left and right edges.
- "Always allow" is now offered for OpenCode's signed `opencode` program, as it is for Claude Code.
- Settings › Passwords now says that Apple Passwords accounts show under sign-in boxes only while Save and fill passwords is on.

## 0.3.5

- A tab whose page uses the camera or the microphone says so on the tab, with a mark for each, and either can be paused from there.
- A tab pulled off the top row or out of the column and let go over the page opens in a window of its own; picked tabs go together, and a window's only page can be dragged out too.
- Payment cards and postal addresses can be saved in Lun and filled into a checkout's boxes after Touch ID: Settings › Passwords, off unless turned on.
- Your own page scripts, Tampermonkey-style, can run from a folder: Settings › About › Developer › Run your own page scripts, off unless turned on. A script's `@match https://site/docs/*` also runs on `/docs/` itself.
- Rest the pointer on a folded pin folder's heading and its pages are listed beside the column; a click opens one and the folder stays folded. Off unless turned on.
- A pinned folder's menu has Delete Folder and Pins, which removes the folder, the folders in it and every pin inside them at once.
- The column can be pulled down to 120 points with its titles kept, as Chrome's vertical tabs, rather than stopping at 176.
- A mouse wheel's notches glide more evenly: they ramp up from rest, run together when you scroll fast, and no longer jump on a busy page.
- Passwords: the list under a sign-in box shows every account kept for the site, and accounts the Passwords app files under a site's domain show up there too.
- 1Password's extension keeps its link to the 1Password app, its helper no longer piles up in the background, and an extension Lun restarts stays unlocked.
- Full screen on a ProMotion display no longer freezes the Mac's own animations, and a window comes back on launch after quitting in full screen.
- With profiles in one window, choosing another profile's space in full screen stays in full screen, with no animation out and back in.
- ⌘T's field gets the keys again after the developer tools were open, Copy Address copies the page you right-clicked or are peeking at, a shortened address copies in full, and Duplicate Tab keeps Back and Forward.
- ⌘T can open another tab every time, as in Safari, even with an empty new tab open; Clear can keep the tab you're on; and Window › Keep Window on Top keeps a window over other apps'. All three off unless chosen.
- Next Tab, Previous Tab and ⌘1–9 can count the pinned squares and pass over pinned rows: all pins as before, squares only, or none.
- Tab can go to every link on a page too, as Safari's "Press Tab to highlight each item on a webpage" does. Off, as in Safari.
- A paused tab can keep the Mac's media keys, so the play key no longer opens Apple Music once Lun is in the background. Off unless turned on.
- ⌘Space can be given to New Tab or another command in Settings › Keyboard, once Spotlight's shortcut is off.
- With icons only, the tab you're on can show a big close button in the middle of its icon, and the address field from any app can also open with Lun in front. Both off unless turned on.
- In full screen, the menu bar can lie over the bars and the page, so nothing in the window moves as it comes down. Off unless turned on.
- With New tab position on Top, the column's New Tab row sits above the loose tabs, where the tab it makes goes.
- With tabs on top and Split View, each half shows its own close button at its own end.
- A small window's title bar zooms on a double-click, and a link that opens a new window stays in the small window.
- Pages and sites: a site's own right-click menu over a picture keeps Lun's away, the site card opens under its button, Darken This Site follows the page after Back, the pointer is an arrow again as it leaves the New Tab field, an empty tab's field sits in the middle of the window, and pages stop reporting their scroll when nothing uses it.
- Importing from a damaged Zen session no longer hangs, and Tampermonkey catches script install links on Greasy Fork again.

## 0.3.4

- A coding agent opening an address on your dev server works in your tab already on it, signed in as you are, and takes that tab to the page it asked for, instead of opening a copy of its own; localhost and 127.0.0.1 are one server. It opens a tab of its own only when it asks for one, or for a size, device or kept profile.

## 0.3.3

- A tab of yours a coding agent works in has the agent's line under the page, in the Agent Lab's look: which agent, what it is doing now, and how many steps it has taken. Steps opens them all over the line, each with how long it took and why one failed, and Copy All copies them; Stop stops that agent. A typed step says which field it went in, and a password only as bullets.
- Watching, the eye on an agent's line: your window goes to the tab of yours the agent works in, so you see what it does, once you've left Lun alone a few seconds and only while it works. Off until you turn it on, for that agent alone.
- "Update ready" is only in the column, or the strip across the top, never over a page.
- Watch Beside, the split button on an agent's line: the tab it works in, beside the page you're on, so you see what it does without leaving yours. It follows the agent from tab to tab, and never makes a split of your tabs or takes its tab out of its group. Watching and Watch Beside are one or the other.
- An agent's tabs in your window are together in a tab group named after it. Once it's done, a line under the tabs it left open offers to close them in one go or keep them; a tab of its own you clicked or typed in is yours and is never closed by it. Agents are also asked to close tabs they're done with.
- The line an agent leaves has its Summary: the pages it went to, each field it changed with what it held before and after (a password only as bullets), and what it pressed, with Copy.
- An agent that worked only in pages of its own, out of sight, leaves "Done" where its card with Stop was, with the same Summary, until you put it away or the next agent comes.
- Ask before submitting, per site: the hand on an agent's line turns it on for that tab's site, and so does Agents Ask Before Submitting on the site's card while coding agents may use Lun. There, before the agent presses a submit button (or a Save, Send, Pay…), types with submit or presses Enter, its line asks you, naming the button, and it goes on only once you say Submit. Don't tells it no.
- Where an agent acts in a tab of yours, the element is outlined for a moment with what it does (type, click…), drawn by Lun over the page, never in it. A Mac notification says when it asks before submitting, when it asks you to take over a page, and when it's done by itself, with what it did, unless you're already looking at its tab.
- While an agent's line asks before submitting, the button it would press stays outlined on the page with "Submit?", until you answer or scroll.

## 0.3.2

- The What's New card has more room and comes in gently: a little wider, with more space around the headline, each feature's symbol on a soft tile in the window's colour, the rest as chips under And more, and its parts arriving one after another when it opens.
- A tab of yours on a dev server on this Mac keeps its console, errors and requests from its first load whenever its site is in Developer Mode, not only while coding agents may use Lun: what your own dev tools in it show next. Turning Developer Mode off for the site lets it go.
- A dev server tab that went to another site and back, or was open while coding agents were turned off and on again, is recorded again from its next load once its inspector answers, a few seconds on; before, it went unrecorded until it was closed.
- A site in Developer Mode (any site on this Mac, by itself) has a status line under its page in the Agent Lab's dark look, in place of the floating bar: its address, the page's size and scale, the console's errors and the failed requests since it last loaded, and Web Inspector, Reload Ignoring Cache, Cache Off and × as before. The page is that much shorter, so nothing of it is hidden under the line, and the address field marks the site "dev".
- The status line's Console and Network open a panel over it: Problems (the errors and failed requests since the page last loaded), Console and Network, the newest in view, each row copied with a click and Copy All for the problems at once, to paste for an agent or into an issue. The page makes room for it as it does for the line, and gets it back when it closes.
- The status line picks what the page is tried on, for that tab alone: a device's size (iPhone, iPhone SE, Android phone, iPad, iPad landscape, Laptop, Desktop), the page laid out at its width at the top of the stage; Light or Dark, as the page's own prefers-color-scheme sees it; and a slow, very slow or offline network. Responsive, Auto and Normal put each back.
- A page of a site in Developer Mode on this Mac whose server isn't running, or is restarting, says it is waiting for it ("Waiting for localhost:3000") rather than that the connection was refused, asks the server each second, and loads by itself the moment it answers. Not for a form, which is never sent again by itself.

## 0.3.1

- Bookmarks and folders on the bookmarks bar can be dragged to a new place along it, as in Chrome and Safari: a line shows where one will go, and dropping it on the middle of a folder puts it in the folder.
- A Settings tab you leave and come back to opens where you were reading, with Find a setting's results too, instead of back at the top (macOS 15 and later). Picking a section still opens it at its top.
- File › Share… has QR Code: the page's address as a code a phone's camera opens, made on this Mac.
- A markdown file in reading mode draws its Mermaid diagrams: a `mermaid` code block (a flowchart, a sequence diagram, a Gantt chart…) shows as the diagram, in Lun's own greys, in the reading page's light or dark. Mermaid comes with Lun, so nothing is fetched to draw one, and a block it can't read stays as code.
- Sync with iCloud takes your history along: the address field offers places you visited on your other Macs, under your own, as "Visited on" that Mac. Each Mac sends its last 500 places, encrypted, at most every five minutes and at once when you clear its history; turning sync off takes them away again. Only the Personal profile's history goes, never a private window's or a space signed out of the others.
- A PDF has its pages and contents a click away: the button in its top corner opens a column of the pages, small, and the document's contents where it has them; choosing one goes there. Back still leaves the PDF, not each page you went to. Reading, finding, zooming and filling in forms stay WebKit's own.
- In full screen, the menu bar coming down no longer pushes the page down with it: the tabs, the address and the bookmarks bar come down over the top of the page, as in Safari, and the page stays where it is, so it doesn't jump or load its layout again each time the pointer reaches the top of the screen. A video filling the screen stays put too.
- While coding agents may use Lun, a tab of yours on a dev server on this Mac (localhost, 127.0.0.1, [::1], .localhost and .test) keeps its console, errors and requests from its first load, as an agent's own pages do, so they are there when an agent asks, even for what happened before it connected. No other site is recorded, nor any private tab, and a tab leaving for another site stops recording before its request goes. With Web Inspector already open on the tab, it is left as it is.
- A coding agent's question has a new box, Use my dev servers, ticked to begin with: the agent may then read your own tabs on localhost and other sites on this Mac, click and type in them, take them to other addresses on this Mac, and read their console, requests (with your cookies and authorization headers hidden) and check, as it does its own. It can't close them, mock, slow or emulate them, run its own script in them or reach any other site's tabs. With Always allow ticked too, it is let in with your dev servers without asking until it goes unused for 7 days, rather than for 30 days at most.
- A coding agent you let use your dev servers has them in mind all the time. The new dev_context tool lists your tabs on localhost and other sites on this Mac, the one you're looking at first, each with its newest console errors and failed requests since it last loaded. `lun context` prints the same as a few lines, and the Claude Code plugin runs it before each prompt, so the agent already knows what is broken where you are looking. It answers only an agent you said to always allow with your dev servers, never puts a question in Lun's window, and prints nothing otherwise.
- The Agent Lab opens when a coding agent first works in a page of its own, rather than as soon as it is let in: an agent working in your dev tabs works where you already are, and no window comes up for it. Window › Agent Lab still brings it forward.

## 0.3.0

- A folded pin folder keeps its open pins in sight, under it: only the pins at rest fold away, and one put down with ⌘W folds away with them. Opening the folder shows everything in it, as before.
- Tabs › Show All Tabs (⇧⌘\, as in Safari) puts every open tab of the space up as a picture, as ⌃Tab's switcher does for its ten latest, and stays up with no key held: click a card or press Return to go to it, the arrows walk it, Escape or the key again puts it away. More tabs than the window holds scroll, opening on the tab you are on.
- With Settings › Tabs › Same tabs in every window on, each tab is one page, as in Arc: picking it in another window moves the page there as it is, still playing, scrolled where it was and with what you typed, rather than loading it again. The window it left shows a card in its place, with the page's last picture and Show Here to bring it back. A page you are typing into, in a call or playing stays in the window showing it until you press Show Here, and one in full screen, picture in picture or the Web Inspector stays put. Private windows never share their tabs.
- Each window keeps its own tab layout: ⇧⌘S puts the tabs down the side or across the top in that window alone, so a laptop window can have them across the top while one on a wide screen keeps the sidebar. A new window starts as the one it was opened from, each window comes back the way you left it after a relaunch, and Settings › Tabs layout still sets every window at once.

## 0.2.2

- A coding agent's page shows in the Agent Lab, a window that opens by itself while an agent works and goes when it's done. With a display to spare it goes there, in front; with one display it waits behind your windows, and Window › Agent Lab brings it forward. Drag it to another display and it goes there from then on, for that set of displays. It never takes your focus: show_tab no longer switches your tab or brings Lun to the front, and a page too big for the Lab is shown smaller, with its size and scale under it.
- A coding agent can lay its page out as a named device: iPhone, iPhone SE, Android phone, iPad, laptop, desktop, 1080p, 1440p or 4K, with that device's size and the user agent its browser sends, built from the Safari this Mac has. Screenshots take the names too, such as iPhone and laptop. The page still sees a Mac's screen and mouse: WebKit has no way to change the pixel ratio or send touch.
- Lun can keep everything of its own in a folder you name: `open -n -a Lun --args --user-data-dir ~/Lun-Work` keeps that Lun's tabs, spaces, profiles, history, bookmarks and settings in ~/Lun-Work, and its cookies and sign-ins apart from every other folder's, so two Luns can run side by side as different people. A relative folder is from where Lun was started. Without it nothing moves. A folder that can't be used, or one given twice, is said, and Lun doesn't start. A coding agent reaches that Lun with `lun mcp --user-data-dir ~/Lun-Work`, however deep the folder is.
- Only one Lun opens a folder at a time. A second Lun started on the same folder, such as a copy of the app opened beside the installed one, brings the first forward, hands it any links or files it was opened with, and closes before reading or writing anything, where the two used to overwrite each other's tabs, history and bookmarks. Luns with folders of their own (`--user-data-dir`) run side by side.
- Lun, started from the command line while it isn't already open, can open straight into a profile: `open -a Lun --args --profile Work`, or `--profile=Work`. A profile of that name is made if there is none, and the next ordinary launch still opens where it did before. A missing or repeated name is said, and nothing opens.
- A coding agent's card at the foot of the column, or its pill in the tab strip, folds away once the agent has asked nothing for a minute, and comes back the moment it works again, so an agent kept connected between tasks no longer holds a row. It stays connected meanwhile: File › Stop Agent (⌃⌥⌘.) still stops it, and its tab keeps its dot while it works.
- A coding agent can save downloads and attach files, in one folder you pick when it asks: tick Save and attach files in a folder… in its question and choose the folder. A download in its own tabs is saved there under a name that never replaces a file, and the column's card names the last one with its size; `attach_file` gives a page's file field files from that folder only, and `list_files` names them. Off unless you pick one, never for an agent let in without asking, never in your own tabs, and your home folder itself, Library, hidden folders and Lun's own folder can't be picked. Stop ends a download still coming and removes what came of it.
- The Agent Lab looks like a browser the agent is driving: its tabs, the address with its lock, and the device it is laid out as along the top; a pointer of its own that glides to each click and ripples, the box of what it touches lit, and what it types shown in a bubble, with a password only ever as dots; each step it took down the side with how long it took and what failed; and the page's size, scale, console errors and failed requests along the foot. Pick one of its tabs to watch it without changing what the agent works in.
- Keep Open in the Agent Lab keeps it as a hub between agents: its tabs stay when the agent goes, their cookies and storage last in a store of the hub's own, and the next agent you let in carries on in them. While no agent is working you can use its pages yourself, without Take Over; a You mark shows where you last clicked, and an agent can ask where you are with the new view_state tool, which never says what is in a password field. Pages on localhost, 127.0.0.1, [::1] and .local addresses wear a small dev badge. Lun remembers Keep Open from one launch to the next.
- A page from a link opened in a small window and kept with Open in a space with its own sign-ins no longer stays an empty grey tab that reloading didn't mend: its page shows in the browser's window as soon as it is kept.

## 0.2.1

- On Wi-Fi that wants you to sign in first, as in a café, a hotel or on campus, a site no longer asks whether to trust a certificate that "can't prove who it is": its page says the Wi-Fi wants you to sign in, with a button that opens the sign-in page in a tab beside it, and Try again once you're in. Lun looks only when a page fails, with one plain request to captive.apple.com, the page macOS itself checks.
- Darkened pages reach what a site draws on a canvas: Google Sheets' grid and Google Docs' writing go dark with the rest of the page, where they stayed white on it. A photo, a chart in colour or a canvas already dark is left as the site drew it.
- Site Information has Clear Cookies and Site Data: it signs you out of that one site and empties what it keeps on this Mac (cookies, storage, caches, for every address under it), then loads the page again. Every other site keeps its sign-in, where History › Clear Browsing Data clears them all.
- An extension that sets the browser's proxy, such as Tailchrome, a VPN's or a proxy switcher, now has it followed: pages and Lun's own requests go through a relay on this Mac that runs the extension's PAC script or fixed servers, and a proxy that asks for a sign-in is answered by the extension itself, as in Chrome. Tailchrome no longer stays at "Preparing helper authentication". The proxy typed into Settings › Privacy still wins, private tabs use it only for an extension let into them, and video calls go around it. An extension added before Lun asked about the proxy permission is asked about once first.
- Superhuman Mail's web app is no longer turned away for not being Chrome: with its extension installed from the Chrome Web Store, mail.superhuman.com goes on to sign in instead of sending you to download its desktop app.

## 0.2.0

- ⌘K's Search Tabs lists every open tab, not only the six last looked at, and every tab that answers to what you type, not only three: the list scrolls past eight rows, and ⌘K held down walks on down it, so any tab is a ⌘K away, as with ⌃Tab.
- A shortcut a website takes for itself, such as ⌘S in Google Docs, can still be Lun's: the first press stays the site's and a line says so, and pressing the same key again right away runs Lun's command, as in Arc. Keys pressed over and over on purpose, such as ⌘Z, ⌘G and zoom, stay the site's.
- With a button per space at the foot of the column, a tab dragged onto another space's button moves to that space, as Move to Space does, and with several tabs picked they all go. The button lights up while a tab is held over it.
- Pinned rows and folders go in any order: drag a pin onto the top of a folder's heading to put it above the folder, or a folder onto a pin to put it beside it, and they stay where you put them. A folded folder takes a pin or a folder after it from the foot of its heading. Folders were always above the pins beside them.
- Escape stops a page that is still loading, as in Safari and Chrome, once nothing else wants it: the address field, find, a peek or a panel still go first, and a page that uses Escape itself, to close its own pop-up, keeps it. A page done loading keeps Escape as before.
- ⌘T on a new tab you have typed something in no longer clears what you typed: the words stay in that tab, and ⌘T opens another new tab beside it. With nothing typed, ⌘T still stays on the empty tab, so no row of empty tabs builds up.
- ⌘-click Back or Forward, click them with the middle button, or ⌘-click a page in their held or right-click list, to open that page in a new tab and stay where you are, as in Safari and Chrome. A two-finger swipe with ⌘ held does the same, with a + on its arrow. Behind, or in front with ⇧⌘, as a ⌘-clicked link.
- A tab's menu has one Pin, without Pin as Row next to it: it makes a row once the space has pinned rows, and a square until then. Right-click a pin › Show as Row or Show as Square to change it. Pin 2 Tabs does the same for several.
- A coding agent sees a page as it would show on screen: a site whose controls fade in, as Google Play Console's do, shows them in a tab of yours the agent works in out of sight, as it already did in its own tabs, so reading the page finds them. With Lun not in front, an agent that connects works in the window you were last in, not always the first one.

## 0.1.13

- With profiles in one window, a two-finger swipe from one profile's space to the next profile's is one slide, as between spaces of one profile: the other profile's tabs are drawn beside yours while you drag, its page comes in as you let go, and its tabs carry on from where your fingers left them. The tabs used to slide out on their own, leave the column empty for a moment, and only then the other profile's came in.
- With profiles in one window, switching or swiping to another profile's space keeps the window at the size and place you gave it. A window made larger than a new window's size could come back at that smaller size each time another profile's window took its place.
- Pages run faster, Speedometer 3.1 among them: the password helper in every frame no longer lays the page out on each thing typed or each Enter a page's own script sends, and no longer watches every change to the page until a password or a code is there.
- A new tab left in front no longer keeps the Mac busy: the faint glow under the address field breathes a few times and then holds still, where it kept macOS's WindowServer redrawing the window, at 40-50% of a core, for as long as the tab stayed open. Switching to another app and back lets it breathe again.
- With Lun in full screen, a video made full screen, or a shared screen in a meeting, fills Lun's own full screen, as in Safari, instead of moving to a new desktop and leaving the window behind it unusable.
- Sync with iCloud on two Macs no longer loses a space made on one of them, or a colour changed there, when the other Mac changes its spaces before it has heard: the two lists are now met space by space instead of the newer one replacing the other.
- The space menu opens at its button again when the button is near the foot of the screen with a second display above it: it opened far away, cut short with a scroll arrow. The profile menu too.

## 0.1.12

- Little Lun is on for everyone who hasn't turned it off: a link from another app opens in a small window to read and close, and Open in (⌘O) moves it to a space. To have such links open as tabs again, turn off Settings › Browsing › Links from other apps open in Little Lun.
- Little Lun opens where you last left it, at the size you left it, instead of around the pointer each time: the first time, or once that screen is gone, it still opens around the pointer.
- Little Lun comes alone: Lun's own window stays behind the app the link came from until you press Open in (⌘O). It came forward behind the little window.
- A tab in a group that has let its page go brightens under the pointer, as every other tab in the column does: only its row's ground lit up, and its title and icon stayed dimmed.
- A pinned square lights up under the pointer, in the column and across the top, and so do a folder's and a group's squares with the tabs as icons: the grey under the pointer was fainter than the one they rest on, so a pin faded instead.
- The page no longer jumps while you pull the column's edge narrower: it was laid out again every 40 points, a frame late each time, so its far side jumped. It now slides with the edge and is laid out once when you let go.
- In Settings, the white behind the section you're on slides to the one you pick, as the tab column's does, instead of a second one showing there at once.
- Right-clicking a picture that is also a link, as in Google's image results, offers Copy Image Address under Copy Image, as a picture on its own does.
- Site search keeps past searches apart by port: a shortcut for localhost:3000 no longer offers what you searched on localhost:4000.
- Bringing things over from Zen puts open tabs back in the space they were open in, beside that space's pins, when Zen's tabs come from its session store: they all went into the first space.
- ⇧⌘D, and View › Darken This Site, darken the site you're on and let it go again, in Lun's light look and dark alike: it is the Dark of the site's Boost. The key did nothing since Darken light pages left Settings.
- The pill that says a website is sharing your screen, as Google Meet's does, has a ✕ to put it away. The sharing goes on and the tab keeps its mark; a new share, or one sharing something else, brings the pill back. An extension's recording keeps its pill.

## 0.1.11

- Links from other apps can open in Little Lun, a small window to read a link and close it, as in Zen's Little Zen: turn it on in Settings › Browsing › Links. It opens around the pointer at the size you last left it, shows the site in a field with Back and Copy, and Open in names the space the page goes to (⌘O), with a menu beside it to send it to any other space. Closing it takes you back to the app the link came from.
- A link from another app opens as a tab in your Lun window when that window is in full screen, as Safari does, instead of in a new window of its own beside it.
- Coding agents can use Lun: Claude Code, Codex, Claude Desktop, Cursor and VS Code connect to `lun mcp`, the helper inside the app, once Settings › About › Developer › Let coding agents use Lun is on, and Lun asks you in its window when one connects. An agent works in headless tabs of its own, with cookies and storage of their own, and has the developer tools: the console, network requests, storage, mocks, throttling, emulation, performance traces, coverage and Lighthouse. `check` says what's wrong with a page in one call, `screenshots` pictures it at phone and desktop widths in light and dark, `compare_screenshot` keeps visual baselines, and `export_test` writes what it did as a Playwright test.
- Show an agent what you mean: right-click an element and choose Send to the agent, or let the agent put a picker on the page and click what you mean. It gets the element, a picture of it, and its source file and line where React, Vue or Svelte says.
- An agent can keep a sign-in in a profile of its own between connections, and show you its tab in a window to watch or take over: sign in for it there and hand it back. It never sees your passwords, cookies, private tabs or Settings.
- Settings › About adds Lun to Claude Desktop, Cursor and VS Code with Add, and has the line that connects Claude Code or Codex, to copy. `lun check`, `shot`, `compare`, `lighthouse` and `open` do the same checks from a terminal or a script, and Lun has a Claude Code plugin with a skill for the workflow.
- Lun comes with 37 app icons to choose from: Settings › Appearance › App icon opens a picker with each one large, at its real sizes and in a Dock on a light and a dark wallpaper, and the one you pick goes in the Dock and ⌘Tab at once. Colours, seasons, materials such as glass, knitted wool and birch bark, and pixel ones; Romfarge takes the colour of the space you're in. Kept in the Dock, Lun shows your icon after it quits too. Papir is the icon Lun has always had, and Finder keeps showing it.
- A tab dragged from the tabs up into the pinned ones stays under the pointer while you hold it: it stuck just under the pinned tabs, so it showed twice beside the place it would land, and the column grew a wider and wider gap as the pointer went up.
- MetaMask gets past its loading screen: it stayed on "Loading is taking longer than usual" for good. Its sandbox takes away, as it starts, every global it doesn't list, and Lun's extension layer looked some of them up only later, so MetaMask's page couldn't reach its worker, its saves failed and its worker heard nothing. Lun now takes them as it starts.
- An extension's rule for one tab stays in that tab. Lun's engine has no tabs in its rules and carried such a rule out in every tab: with Mobile Simulator on, every page in every tab was asked for with a phone's User-Agent and without the cache, so pages loaded slowly or came out wrong. Such a rule is now left out, and listed among the extension's errors.
- An extension's button inside a website that asks for every HTTPS site, such as Allow all sites, opens Lun's question and, once you say yes, lets the extension reach other HTTPS sites: Lun waited on a check of its own first, which cost WebKit the click, so the request failed with "Must be called during a user gesture".

## 0.1.10

- Adding a passkey on a site that asks for attestation, as mathjobs.org does, brings up the Mac's passkey window: macOS refused the whole request ("Passkeys do not support attestation") and the page said it timed out. A passkey from the Mac is now asked for none, as in Safari; a security key still gets what the site asked for.
- On a Mac that has never been asked whether Lun may use its passkeys, sign-in fields no longer offer none with no way to change it short of pressing some site's own passkey button: Settings › Privacy & Passwords has Allow… under Save and fill passwords until macOS has been asked, and says where to change it if the answer is no.
- ⌘R reloads the page in Google Sheets, as in Safari, instead of filling cells to the right. To give the key back to a page, clear Reload Page in Settings › Shortcuts.
- Closing the last window with its red button stops the sound its tabs play, as Safari and Chrome do: a video went on playing with no window to show it, since a tab playing sound is kept awake. The tabs it paused sleep with the others. A video floated out of the window, in Picture in Picture or in a small window plays on, and so does a call or a screen recording.
- A SoundCloud track, or any player you paused, is still where you left it when you come back to its tab: a tab whose page played sound now waits at least two hours from when it was last heard before it sleeps, since a woken page starts the track again from the top. When the Mac runs short of memory it sleeps as before.
- Pages scroll at about 60 frames a second, as in Safari: on the power adapter they went to 120, and busy pages such as YouTube's home stuttered as they scrolled.
- A peek's page is as sharp as the same page in a tab: its text was a little soft, most of all on a 1x screen, until the window next changed size. WebKit's drawing was left a fraction of a pixel off as the peek grew in.
- At a page zoom other than 100%, a frame a page loads hidden and shows later, such as a sign-in prompt or a password manager's list, is drawn at the zoom: it came out at another size than its box, too small or cut off at its edge.
- ⌘V pastes into the text fields in Settings, Find a setting and a search engine's keyword and address among them: there it did nothing. ⇧⌘V and ⌥⇧⌘V are as before.
- With several tabs picked, Tab › Pin Tab and Pin Tab as Row, and their keys, pin all of them, as their right-click menu does: they pinned only the tab in front.
- Close Tab in a pinned tab's right-click menu (and Close N Tabs for picked pins) is greyed out once the pin is already asleep on its own page: closing a pin only puts it to sleep, so there was nothing left for it to do and it seemed broken. Unpin takes a pin away.
- A private window shows none of your pinned folders, as it shows none of your pins: the space's folders were drawn there, empty. No folder is made from a private window either, and nothing it does changes the folders in your other windows.
- ⇧Return in Find on Page goes back to the previous match, as in Safari; Return still goes to the next.

## 0.1.9

- Sites that keep you signed in with a session cookie keep you signed in after you quit and open Lun again, after a crash, and when a tab wakes from sleep after macOS ended WebKit's network process: Lun saves those cookies (for you alone, out of backups, never synced) and puts back only the ones that are missing, so a cookie a site has since renewed is never replaced by an old copy. Sign out of everything, a deleted space or profile, and Start with a fresh window take them with them. Private windows keep nothing.
- A YouTube playlist, or any player, in a tab behind another or with Lun behind another app goes on to the next video by itself. WebKit slowed the hidden page and let it be suspended between two videos, so the next one waited until you went back to the tab, and YouTube could say it wasn't connected. A tab playing sound now keeps running at full pace until 30 seconds after its sound stops.
- Raycast, BetterTouchTool and other hot key apps keep working after you type a password in Lun. The Mac's lock on the keyboard while a password is typed (Secure Event Input) is let go of as you switch or close the tab, switch app or an agent finishes typing, instead of staying on until Lun quits.
- The address field is quieter, as in Arc: at rest it shows the address and your pinned extensions; the site controls and the extensions puzzle appear when you point at it. Boost moved from its paintbrush into the site controls, as their first row (⌥⌘B still opens it), and a boosted site shows a dot in your space's colour on them.
- Teams' Shared and Files tabs show SharePoint instead of "We can't show this content here", with Prevent cross-site tracking still on: a few sites one company runs under two names (Teams and SharePoint, YouTube and Google) keep their cookies inside each other, as Safari does for Microsoft's sign-in. Every other site stays as it was. Microsoft's sign-in asks on Lun's own card now, not the Mac's alert.
- A video call keeps going with Lun's window covered by another app: the camera stalled, and Google Meet's mini window froze with it. With another app in front, the first click on a button in Meet's mini window is a click on it; it took two.
- An extension's new tab page that sends the tab straight on to a website no longer risks Lun quitting: a tab's page that is let go of is held a moment and let go by Lun itself, never in the middle of the page drawing.
- An extension that waits for its Mac app to speak first, as Bitwarden does, no longer leaves that app's helper running each time the extension's background starts again: they piled up while the Mac sat idle, over a hundred overnight.
- What's New says when an update jumped over versions: "You missed 2 updates on the way here", with Show for a list of them, each going to its own card. Lun has always updated straight to the newest version, never one at a time.

## 0.1.8

- Boost a site from the paintbrush beside your extensions (⌥⌘B), laid out as Arc's: drag a colour on its pad and the whole site takes it (Zen browser's recolouring), make it dark, pick one of twenty Mac faces, a text size and case, see and put back everything you hid on it (Zap), add your own CSS (Code), turn it off for the site, and share it as a file that Lun opens with a yes or no. Edit Site Style and Hidden on This Site are part of it now, and your existing site styles and boosts carry over.
- A link clicked in another app always shows its page, even with Lun hidden, in the Dock, in full screen or on another desktop: it opens on the desktop you're on, in a window there, one brought there or a new one, a page already open goes to its tab, and Lun tries once more if it isn't in front.
- History, Downloads, Bookmarks, Passwords, Archived Tabs, Extensions and Bring Things Over look like Settings: its title and headings, and the chosen line down the side in your space's colour. Downloads is a list of files like the column's tabs, with how far a download has come under its name; it says "2 hr ago" in English on a Mac in any language, and Remove on a password asks first.
- Lun's questions are its own: deleting a space, renaming one, a page's alert or sign-in, Clear History and Quit ask on a card that looks like Settings, not the Mac's alert. Return answers, Escape cancels.
- With Favorites on, pinning a tab keeps it in the space you're in, as in Arc: as a row with Pinned rows on. Add to Favorites in a tab's menu, or a drag into the squares, puts it in every space; Remove from Favorites takes it back out.
- The loading line, the ring round a field you're typing in, the line where a dragged pin or bookmark lands, and an agent's mark wear your space's colour, not the Mac's blue. A space with no colour shows them in grey.
- The grey dot after the title of the tab you're on is gone. It was the Liquid Glass pane meant to sit under that tab, shrunk to a dot; now it fills the row.
- An empty new tab closes when you leave it with nothing typed in it, as in Arc and Safari: click another tab, switch space or open a link, and no stray "New Tab" stays behind. One with something typed in it stays, and so does the window's only tab.
- A tab put to sleep looks the same as one that's awake, as in Arc: its title, icon and pin are no longer greyed out.
- Your space's colour picker is laid out around its pad: light, auto and dark under it, every look as a round chip, and Strength and Grain as tracks that show what they do. In Settings it sits beside a larger pad.
- Dragging Grain, Strength or a colour in your space's colour picker is smooth: the window follows each move without redrawing everything else.
- The Translate sign's card says which language into which, with Show Original as a button and Always translate as a switch. While it works a line runs along it; when it fails it says why and offers Try Again.
- The Lun for iPhone card is set as What's New is, and its email field and button are always there; they went missing while offline.
- History, Bookmarks, Archived Tabs and Downloads show each site's own icon, even for sites you haven't had open lately, and Downloads shows each file with the Mac's own icon for it.
- Bring Things Over shows each browser's own icon beside its name, found wherever its app is installed; a browser whose app is gone wears its first letter.
- The ring round the space you're on stays round a dot while the space changes: it fades from one dot to the next instead of sliding through the gap between them.
- Swiping between spaces with the page as a card, the pins and tabs sliding by stay inside the column instead of running up against the page.
- The address bar above the page is slimmer, 36 points instead of 48, and dragging it moves the window; a click still edits the address.
- Put to Sleep works on a pin in the space you're in, from its menu, Tabs › Put to Sleep or a few tabs picked together. The pin keeps its spot in the row and wakes when you click it; a pin whose site may send notifications still stays awake, and pins are never put to sleep on their own.
- A tab a page opens while ⌘ is held goes behind, as a ⌘-clicked link's does and as in Safari: a command palette's ⌘↵ or a ⌘-click on a row that opens a tab. ⇧ as well brings it forward, for the middle button too.
- "Opened in a new tab" goes to the tab: click it, or its Go to tab link, and the tab is in front.

## 0.1.7

- Settings is down to the choices that matter: 96 rows became 41, and nothing is hidden behind More options. What went is now Lun's own choice; if you had changed one of them, Lun's choice takes over.
- Appearance opens on your space's colour: the field of colours, with its strength and grain, right in Settings. It works with Spaces off too, for the one window.
- Address bar is one choice: Hidden, In the column, or Above the page. Bookmarks bar is one too: Off, Above the page, or In the column.
- Every row in Settings has its icon, and the page you're on wears your space's colour.
- The column's foot is calmer: Bookmarks on the left, your spaces in the middle, Downloads on the right. Pinned extensions and the puzzle sit beside the address, as in Arc.
- What's New is a card for each version, from 0.1.0 on, with a painting, a few things worth trying and the rest in a line. It wears your space's colour, and ‹ › step through the versions.

## 0.1.6

- Private windows: ⇧⌘N, File › New Private Window and Open in Private Window open a window of their own, with no spaces or pins, a violet ground and a mark that says so. Nothing in it is saved, and closing it ends it.
- Favorites, in Settings › Tabs & Spaces: the squares at the top become large tiles, the same in every space, as in Arc. Off unless turned on.
- Pinned squares in colour: sleeping pins keep their icons bright, and the one you're on is solid and edged in its icon's own colours. Off unless turned on.
- A space's colour: a field of colours to pick from, with up to three points, an angle, a grain from none to coarse, Light, Dark or Auto for each space, and a set of ready-made looks. A dial sets how strong the colour is, from Subtle to Vivid, and any colour can be chosen.
- Pinned folders hold folders as deep as you like, and a tab group can sit inside another.
- Send links to a space takes rules of four kinds: links from an app, addresses that start with or contain something, or a whole site. After you move a tab to another space, Lun offers to make it a rule. Set Up Like Arc turns it on.
- Clear History asks how far back: the last hour, today, today and yesterday, or all of it.
- Share… in a tab's and the address's right-click menu, and File › Share… on ⇧⌘I, open the system's share picker, to AirDrop a page to your phone.
- Resting the pointer on a pinned or loose row shows its page, as on a pinned square.
- A right-click on a bookmark offers the bookmarks bar's menu wherever the bookmark shows: in the list under the bookmark button, on the Bookmarks page, and in a folder's menu or the bar's » menu.
- A new tab's site tile whose page is pinned in this space goes to the pin instead of opening it again; ⌘-click still opens a new tab.
- New switches in Settings › Tabs & Spaces, off unless turned on: ⌘W on a window's only page closes the window; ⌘W closes the tab while ⌘L's address field is over it; and switching tabs by key (⌃Tab, Next and Previous Tab, ⌘1 to ⌘8) leaves out pinned tabs.
- A switch to leave out the New Tab row under the tabs in the column, in Settings › Appearance.
- The downloads card drawn as the site card is, on the column's own ground and the space's colour.
- A tab closed or put to sleep ends its page process, even while something in Lun still holds its page: a page that never answered kept a process of a gigabyte or more running with no tab, and the Mac ran hot.
- Passkeys sign in from a frame of another site when the page allows it, as Meta's sign-in does.
- Switching spaces, a Settings page, an empty tab or a Split View pair in front comes with the column, not a second after it.
- Swiping into another profile's space, the tabs carry on the way the fingers went.
- ⌘T's field on a plain new tab keeps the keys, where on macOS 27.2 it lost them after half a second.
- With Glass on and the address bar above the page, the line under the row is at its foot, not across its middle.

## 0.1.5

- Peek at Sidebar, in the View menu and Settings › Shortcuts: a key of your choosing brings the hidden column out over the page as the pointer does, and a click on the page, a tab, Esc or the key again puts it away.
- Put to Sleep, in the Tabs menu and Settings › Shortcuts: goes back to the tab you were on before and puts the one you left to sleep.
- With Profiles in one window on, the space buttons show every profile's spaces, in the order ⌃1 to ⌃9 counts them; a click on another profile's space goes to it.
- Drag pinned extensions along the bottom row into an order of your own. It is kept across restarts and in every window.
- A closed pinned row shows × under the pointer, which removes the pin in one click; ⌘Z right after brings it back where it was.
- File › Export Settings… and Import Settings…: your settings and shortcuts in one file, for another Mac or a new start. Import says what will change and asks first.
- With the tabs across the top, closing another tab while a video plays no longer sends the video into Picture in Picture.
- The update bubble shows once when the hidden column is brought out, not twice, one over the other.

## 0.1.4

- Lun runs on Intel Macs: every release has a second download, `Lun-Intel.dmg`, which keeps itself up to date with the Intel build.
- Sync with iCloud, a new switch in Settings › General: open tabs, pins, spaces, bookmarks and a few settings, kept in your own iCloud between your Macs. It is off until you turn it on, and it is new: so far it has been tried on one Mac.
- With Sync with iCloud on, a Mac that starts empty never clears the bookmarks, pin folders or spaces of the others, and two Macs turned on at the same moment keep the pins, bookmarks and spaces of both.
- The downloads button is always there, at the foot of the sidebar or in the top bar, and opens the list even with nothing downloaded yet.
- After an update, a small card lists the switches the new version added, each with its switch and a line of what it does, and the ones from earlier versions that are still off.
- A copy of Lun that Apple's Passwords helper won't run for no longer offers to connect it under a sign-in box; Settings says what it needs.
- A list under a sign-in box that only offered Apple Passwords no longer covers a password manager extension's own menu.
- ⌘S: a site's header and menu move with the sidebar on every frame, instead of standing off to one side and snapping into place as the page settles.
- With the column hidden and brought out by the pointer, back, forward and reload line up with the window's buttons again; the buttons move with the column.
- Spaces and pins come over from Dia again: its copy was read as the wrong kind of database, and the error blamed the Keychain.
- After a video has been in full screen, a new tab no longer shows a frozen frame of it until its page draws.
- An extension's new tab page that puts the cursor in a box of its own no longer gets Lun's address field over it.
- An extension's redirect rule with a choice in its pattern (Clickbait Remover for YouTube) works, where it was dropped without a word.

## 0.1.3

- Refuse cookie banners, a new switch in Settings › Privacy: a site's cookie pop-up is answered No and closed, with DuckDuckGo's autoconsent. Its rules come with Lun, and nothing is fetched for it.
- The address bar can sit above the page with the tabs down the side, with back, forward, reload and the extensions beside it, and it stays when the sidebar is hidden.
- Full screen stays on this desktop, a new switch in Settings › Browsing: a video fills the screen where it is, without the slide to a desktop of its own.
- All three are off to begin with.
- Bring Things Over can bring a Chromium browser's sign-ins: tick Sign-ins and its cookies come too, so you don't sign in again on every site.
- A pin kept in every space keeps one page as you change space, so music or a call in it plays on. A space with its own sign-ins keeps its own.
- Swiping between spaces, the window's colour goes from one space's to the next with the tabs, and the ring on the space buttons moves with them.
- Drag a space's button at the foot of the column to move the space. Swiping past the last space takes a longer stroke to bring the New space card, with a disc that fills in and a tap on the trackpad when you have gone far enough.
- A new version first comes as a small bubble at the foot of the column, with Restart and ×, or in the page's bottom corner when the column is hidden or in icons.
- The floating video can be sized from any of its four corners with a mouse, and it keeps its quality with players that match their picture to its size.
- A downloaded file says that Lun downloaded it and where from, in Get Info and when macOS asks before it is first opened.
- A site that is always allowed the camera or microphone finds them as it loads, so Google Meet no longer says they were not detected.
- Closing the first of two windows no longer writes its tabs over the other window's: a quit from another space brought back the closed window's tabs and lost the open one's.
- A tab made with ⌘T from a pin, closed, puts you back on that pin, where it could leave an empty tab or land on another pin.
- Open in Small Window is in the Tabs menu and a tab's menu again, and Print, Share, Save Page As and Export as PDF in a small window act on its own page.
- A link pasted into ⌘T or ⌘K finds the tab that already has the page, tracking tags or not.
- Find's current match stays black on orange on links. With the column hidden and Split View on, opening Find no longer turns the column inside out.
- Reading mode breaks its lines more evenly, with fewer short last lines.
- With Pinned rows on and none yet, a tab dragged under the squares becomes the first pinned row.
- The disc a back or forward swipe brings in grows from its own edge. The hidden column forgives a small overshoot past its edge.
- With Glass on and the tabs on the right, pulling the column's edge no longer shows a strip of the page through the column.
- The pointer that picks things to hide, the New space card and a tab's own field no longer stay up under ⌘K's field: one at a time, so Escape and ⌘Z act on the one you see.
- A key of your own for New Tab or Open Address, held down, no longer raises and lowers the field over and over.
- Extensions: FrankerFaceZ shows its styles and icons on Twitch, uBlock Origin Lite's stand-in scripts load in place of the ad scripts it blocks, `chrome.sidePanel` has `getLayout`, `onOpened` and `onClosed`, and a page that was open before its extension loaded reaches it without a reload.
- Sync with iCloud never sends "no pins" as where a Mac starts, so a Mac joining can't clear another's pins.
- YouTube's "Ad blockers are not allowed" dialog comes up less: one of the tests it shows it by is passed.
- The column as icons no longer draws every tab's tile again when something else in the window changes, and scrolling asks a little less of the page. The glow under an empty tab's field rests while its window can't be seen.

## 0.1.2

- After launch Lun rests in one process, at about 40 MB instead of 66, and the column only draws the rows in sight.
- Pages redraw less for links, forms and address changes.
- File › Export Spaces writes every space to a file, and Bring Things Over brings spaces from Ardia, Yab and Dia.
- Developer Mode for local sites: a bar with the whole address, Web Inspector and Reload Ignoring Cache. Any site can turn it on from its site card or with ⇧⌥⌘I.
- Hide Elements hides everything that looks the same, and can move and resize an element.
- The floating video works with any site's player. Google Meet opens its own mini window.
- A new tab can show your sites as chips on its card. Home bookmarks and your own site styles are on to begin with.
- Pins show a speaker when their page plays sound, and a preview of the page when you hover over them.
- Split View has its controls in a capsule over the page.
- New screenshots appear in Downloads as they land, and a new download flies into the downloads button.
- Paste and Go in the address field's right-click menu. Arrows in Settings put profiles in order.
- Back, Forward and Reload are dimmed rather than hidden when they can't be used.
- Icons only on the bookmarks bar carries over to the sidebar. Return in the address field from another app opens the top suggestion.
- New switches, all off to begin with: Copy captures only, Double click to rename a tab, and the loading line.
- A site that couldn't be found for a moment, as the Wi-Fi changes or a VPN comes up, loads by itself after a few tries.
- Sync with iCloud says why it isn't syncing, tries again, and names the profile that syncs.
- Extensions: NordPass's popup keeps its size, ClickUp Brain starts, and the Fabric clipper no longer reloads pages in a loop.
- Downloads into a folder macOS keeps Lun out of ask once where to save.
- Sign-in windows open after a page notes the step in its address (Teams). SharePoint's and OneDrive's Open in desktop reach Word and Excel.
- ⌘Tab back to a page in full screen brings the full screen back, and screen sharing can pick a video in full screen.
- In Split View a page keeps its caret, and a pin's page moves into the pair as it is.
- A picture inside a link keeps Open Link in New Tab. A typed address that redirects finishes from its own name next time.
- Media keys stay with the tab paused last, What's playing lists every tab playing out of sight, and a music site paused from the sidebar keeps its row.
- Code boxes captioned in other languages are filled, and Apple Passwords rows say which entry they are.
- The hidden sidebar comes out at the screen's edge and leaves a page's own buttons in its band alone; a drag in the page no longer brings it.
- Find a setting answers each key at once. ⌘⌫ deletes the line over an offered address ending. Darken pages keeps frames in their own scheme.
- Deleting a profile before WebKit has started no longer crashes Lun.

## 0.1.1

- Sites load the first time: "Try HTTPS first" is off again, so a site without HTTPS no longer hangs until it times out.
- A link from another app opens in a tab, not in a small window.
- Bookmarks has a page of its own: folders in a tree beside a table or a grid, with drag and drop.
- Passwords can be checked for reused and easy-to-guess ones, on this Mac only, with filters for each.
- Hold a tab over another in the column to split the two. Scroll Together keeps a split's pages in step.
- With the column hidden, resting the pointer at the top edge brings back Back, Forward and the address.
- The floating video shows the live picture straight away, small swipes place it exactly, and a pinch sizes it.
- Tabs opened behind the page load a few at a time, and the session is saved off the main thread.
- A tab is no longer closed by a download, by its page calling close, or by a page handed off from an iPhone.
- A rare crash when a tab closed just after its page drew is fixed.
- The screen-sharing pill can be dragged aside. The column's edge keeps its resize pointer. Add Image to Photos. AppleScript can switch tabs. A short note when a link opens behind a hidden column. A tab's menu says why it stays awake.
- Every control gives under a press and answers the pointer. The last of the Mac's own checkboxes, sliders and pickers are Lun's.
- Settings › Privacy can clear History, Cookies and Cache. Site permissions list the sites you have answered.
- Settings is 72 rows: "Roomier tabs" is gone.
- Signed with Lun's own provisioning profile: a proxy's password and "Always allow" for a coding agent are kept in the Mac's protected keychain again.

## 0.1.0

The first Lun.

- A new look for the column, the tabs across the top, Settings and every page, light and dark.
- The address opens where it stands, as one card with its suggestions; a new tab is one larger card.
- Settings is 74 rows on eight pages, each opening on the few most people come for.
- Extensions have a page of their own, and a new extension's button is pinned from the start.
- One motion system: every transition and every press answers the same way.
- Its own name, icon, bundle ID, signing, data folder and keychain items.
- Updates come from Lun's own releases on GitHub.
- No mailing list or iPhone waitlist. Send Feedback opens a draft issue.
