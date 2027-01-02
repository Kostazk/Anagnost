# Privacy

*For Anagnost 1.0.0, 26 December 2026.*

Anagnost has no account, no advertising, no analytics and no server. What you save, read, quote and
write stays on your phone. Tags and the reading of pictures are made on the phone, and so are summaries
and voices unless you choose ones from online. Translations are not: DeepL makes them, when you ask for one.

Something leaves the phone only when a feature needs it. This is all of it.

| When you… | What is sent | To |
|---|---|---|
| save an article from a link | a request for that page and its pictures, as a browser makes | that site |
| save an article with a video in it | a request for the video's picture, which names the video | the site the video is on: YouTube, TikTok, Instagram and the like |
| save a thread from X | which post you asked for | FxTwitter, a public service that shows posts outside X; and X |
| save a video, or get its words | a request for its page, as a browser makes | YouTube, TED, Vimeo or whichever site it is on |
| have a video read in its own voice | the video ID, app identity and playback requests through YouTube’s embedded player, which can use its own cookies and ads | YouTube |
| play a site's own recording | a request for the sound file | that site, or whoever keeps its recordings |
| open a page in the browser inside the app | what any browser sends. What you sign in to stays signed in, on the phone | that site |
| follow reading lists | a request for the lists at the address you gave, every few hours while you use the app. Not what you add or read | whoever keeps them online |
| have your notes on the app sent to GitHub, to a private project of yours with a key you made for it (off until you set it up) | each note you write: its words, the page you were on and what you were reading there, a picture of the screen unless you leave it out, and the app's log of errors. Nothing of a secret shelf | GitHub, into that project. One that is not private is refused |
| connect Instapaper | your access token, which articles have come, what you archive and what you highlight | Instapaper |
| have something translated | that article's words and its title, with the key of your account | DeepL. Its terms say what it keeps, which can differ between a free and a paid plan |
| have summaries written online, on a key of your own (off until you choose it) | each long article you add, its words and title, and text you paste. Never what is on a secret shelf | the AI service whose key it is, or, when that one fails and you gave keys for more, the next of them. Its terms say what it keeps, and some learn from what is sent on a free plan |
| back up to a server of your own | the backup, with your user name and password | the address you typed, and nobody else |
| sync your places over WebDAV or KOReader | places, quotes, bookmarks and reading time. Never the articles, nor anything on a secret shelf | the address you typed |
| download a voice or a model | a request for the file | GitHub or Hugging Face |
| have something read in an online voice, on a key of your own | its words: the first sentence or two as you open it, a minute ahead as you listen, and the rest only if you keep it for offline | the service whose voice you picked: Google, OpenAI, Microsoft or ElevenLabs |
| hear a sample of an online voice, or try it on an article | a request for the recording, or a short line of the app's own to say; trying it on an article sends that sentence | the service whose voice it is |
| use the older features for books: catalogues, web novels, the AI companion | what each says when you set it up. The companion needs a key of your own, and nothing goes to it without one | the service you choose |

The app also asks GitHub every few hours whether there is a newer version. That can be turned off in
Settings.

GitHub, Hugging Face and the sites above see your phone's internet address, as every site you visit does.

## What is kept where

- Articles, places, quotes, summaries and translations are in the app's own folder, which other apps
  cannot read on Android 11 and later. On older versions, an app you have let into all your files can.
  Uninstalling Anagnost removes them.
- Passwords, keys and tokens are kept there too, and are in no backup.
- Quotes as files, if you turn them on, are plain files in the folder you pick, for you and any app
  that can read that folder. What is on a secret shelf is never written there.
- Backups are not encrypted. Whoever can read the folder or the server they go to can read what you
  saved.
- A backup is never sent to an address on the internet that is not https. Syncing to one asks you first.

## Problems

Notes on the app, which you write yourself (by shaking the phone, if you turn that on), stay in the app's own folder with
a picture of the page each was written on, until you copy their words out or delete them. Nothing of a secret shelf goes in.
If you name a private project of yours on GitHub for them, in App notes, each is sent there too; deleting one on the phone
does not delete it there.

A problem report is a file you share yourself, with whom you like, or send to that same project. It has the app's errors with titles
and personal details taken out, your phone's model and its Android version.
