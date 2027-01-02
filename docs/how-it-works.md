# How Anagnost works

What each part of the app is for, what was tried, what it stands on, and where it stops. The
[changelog](../CHANGELOG.md) says when each came. How the reader, the voices and the book formats work
is in TomeVoice's own design documents ([index](README.md)), which this does not repeat.

Three rules run through all of it:

- **On the phone.** No server, no account, and no key needed for anything to do with articles.
- **By shape, not by site.** A rule that names a website breaks when that website changes. So things are
  told by what they are: a list of rising times with words beside them is a transcript, whoever made it.
- **Lean on what others keep up.** Where an established project does a thing well, it does it here too,
  or is asked for a second opinion.

## Finding the article on a page

A page has menus, sign-up boxes, other stories and comments around the thing you came for, and no two
sites build it alike.

Every page is read three times: by the app's own reader
([`article.dart`](../app/lib/article.dart)), by Firefox's
[Readability](https://github.com/mozilla/readability), and by
[Defuddle](https://github.com/kepano/defuddle), which Obsidian's web clipper uses. The reading that the
others bear out is kept. When one of them stops in the middle, or takes the comments along, the other
two outvote it.

It was tried on 1,050 pages whose text is known, and what went wrong there was put right in general, not
for the page.

*Where it stops:* a page that only shows its text to people who are signed in shows the app nothing
either. The browser inside the app is for that: you sign in there, as you would anywhere, and it stays
signed in. The app does not go round paywalls or "are you a robot" checks.

### A plain look for what is set apart

Some sites put much of their meaning in boxes, tables and columns, and read badly with all of it
stripped away. Keeping their styling would make every article look like its website. So the app asks
only *what a thing is* and draws it in its own hand ([`set_apart.dart`](../app/lib/set_apart.dart)): a
box is a thin frame with a small name, a quotation has a line beside it, a list has its points, a small
table has rows and columns. Colours, sizes and fonts of the site never come along.

A line break is kept where the writer made it: a poem's, an address's. The paragraph is one run of words to
the voice, the search and your place in it, and which of its spaces end a line is noted beside it
([`lines.dart`](../packages/tomevoice_document/lib/src/lines.dart)). Some sites make each line of a poem a block
of its own, or only type it in lines; those are told by what the page calls them. Lines that all stop where a
width ran out, with their sentences going on in the next, are taken for a wrapped paragraph and joined.

*Where it stops:* how far a line is set in from the margin is not kept.

## Pasting a page

Select all, copy and paste brings the menus along, and often no address.
[`formed_text.dart`](../app/lib/formed_text.dart) looks for the run of paragraphs that is an article,
takes the headline over it for a title, turns lines that stand alone in bold into headings, and leaves
the rest out. "Keep everything" puts it back. If the copy brought an address, the page is read from there
as well.

A transcript is known by its times, and laid out as speech in paragraphs, without them.

## Threads from X

X shows a thread only to people who are signed in. The app asks
[FxTwitter](https://github.com/FxEmbed/FxEmbed), an open-source service many people use to share posts,
for the post you shared and the rest of its author's thread
([`x_thread.dart`](../app/lib/x_thread.dart)). Quoted posts come along and are marked as quoted, so that a
summary does not take them for the author's own words.

Many threads are photographs of pages. Those are read on the phone
([Tesseract](https://github.com/tesseract-ocr/tesseract)), and the words are put under the picture. A page
in Greek is read a second time for names in Latin letters.

*Where it stops:* if FxTwitter is down or closes, only the words of the one post can be had, from X itself.

## Videos

YouTube allows no other app to take a video's sound, and changes often enough that a project taking it by
force needs mending every month. So the app does not. It opens YouTube's own page inside the app, where
the transcript is a button away, and takes the words that page shows
([`transcript.dart`](../app/lib/transcript.dart), [`video.dart`](../app/lib/video.dart)):

- The transcript is found **by its shape**, not by the names YouTube gives its parts.
- If the button cannot be found, you tap it yourself, and the words are taken when they show.
- On other sites, a transcript written out on the page, or the captions the player carries, will do.

Captions that a machine wrote have no full stops, which leaves a voice without breath. A small model in
the app (from [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)) puts them in, in English, and changes no
word. The time of every word is kept, for "Watch from here".

A video inside an article is a picture that leads to it. The page seldom has that picture, so it is asked
of the video's own site, in the way that site shows it to any page with the video in it. That changes now
and then too. When it does, a plain picture with the same button stands there, and nothing else is lost.

### A video in its own voice

On a screen as wide as an unfolded phone's, the page of a YouTube video whose words have been saved with
times has the button Listen in the video’s voice, and the menu while reading it the line Try the video’s
voice ([`youtube_voice.dart`](../app/lib/youtube_voice.dart)). When it cannot be used, the button says what
is needed first. The
words are on the reader's own pages ([`paged_view.dart`](../app/lib/paged_view.dart)), set as Reading
settings set them. Only the top corner differs: YouTube's embedded player is there, and the lines go round
it as it is when tucked half away. A tab slides it out whole and back: then it covers the ends of a few
lines, and none of them moves. It opens whole, so that an advert can be seen, and slides away by itself
once the video plays, unless it has been moved by hand.

The wash follows the saved caption times. They are cut to whole seconds, so they are read half a second
late, and there is one to a caption, so within it the sentence being said is told by the share of its
letters. Of a sentence longer than its caption, the words being said are darker. A tap goes to a sentence.
Turning the page is a look around, as while a voice reads, and Back to reading returns.

The player pauses when the app leaves the foreground. Anagnost’s voice can take over at that sentence, and
does so if the player reports an error, or stands still and YouTube no longer answers. It is the usual
voice, or whichever stands in for it. An advert stands still too, but then YouTube does answer: it is waited
for, and the page says that the voice could go on. YouTube’s normal adverts and controls remain.

## The site's own recording

Many magazines have their articles read out, by people or by machines, and do not say which second belongs
to which sentence. The app finds out for itself ([`recordings.dart`](../app/lib/recordings.dart)): a small
listener ([Whisper](https://github.com/openai/whisper) tiny, 42 MB) hears the recording on the phone, a
little ahead of you, and what it hears is lined up with the text. It need not hear every word right, only
enough of them in order.

So the recording is lit as it is read, can be tapped, sped up and left at a sentence, like any voice. Music
the site has put before the first word or after the last is passed over. It
plays before all of it has arrived, and is deleted when the article is finished.

*Where it stops:* a recording that says something else than the text (an interview about it, say) plays,
and the place in it is a guess.

## Voices over the internet

The voices on the phone need no connection and cost nothing. Those of Google, OpenAI, Azure and ElevenLabs
need both, and a key of your own. The app tries to ask for little and never to be caught without
([`scheduler.dart`](../app/lib/scheduler.dart), [`online_speech.dart`](../app/lib/online_speech.dart)):

- **As an article opens,** its first sentence or two, about 200 characters at most, so that Play is heard at
  once.
- **While you listen,** one minute ahead. If answers are slow or do not come, three, until five good ones in
  a row.
- **When you skip** past what is ready, the first clause where you land, then the minute after it. Tapping
  on through sentences asks only for the one you stop at.
- **When the connection goes,** what is ready is read first. Then a voice on the phone reads on: the first
  of those you have starred, or else the one you had before or use most. The online voice is asked again
  every ten seconds, later every thirty. It comes back at the start of a sentence. A request that stalls is
  given up after six seconds when you are waiting for it, and twelve when you are not.
- **The rest of an article** only when you choose Keep for offline.

What comes is Opus in an Ogg file, about 4 kB a second, and is kept as it came, at the voice's own speed;
your speed is made on the phone. It stays with its article until that is finished, so going back costs
nothing. Beyond 200 MB, what was heard longest ago goes first, but never what you kept for offline.

Google gives away a number of characters each month and charges past it, and a budget set there only sends
an email. So the app counts ([`voice_use.dart`](../app/lib/voice_use.dart)): every sentence, by the
characters Google bills, before it goes. At 98% of the free amount it sends no more, and another voice
reads on, unless you have said how much a month may cost. WaveNet and Standard voices are taken to
share one amount, as Google's price page can be read either way. The month is taken to turn at midnight
in California, as Google's bills do.

When a voice fails for good (its key refused, its free hours gone, its speech engine not answering), the
next of your starred voices reads on, in the order you have put them
([`scheduler.dart`](../app/lib/scheduler.dart)).

Voices are looked for on one page ([`find_voice_screen.dart`](../app/lib/find_voice_screen.dart)), one choice
at a time: whose voices, made where, by what, and then the voice. A sample
is Google's or the voice's maker's own recording where there is one, which costs nothing; another is made
from a set line. What was being read is paused, not stopped, and goes on from the same word.

*Where it stops:* the count is of what this phone has sent since the counting began. The same key used
elsewhere is not in it. A jump to another chapter is silent for as long as the service takes to answer,
usually under a second. A phone that cannot read a service's Opus is sent plain sound, which is heard and
not kept, so there Keep for offline says it cannot be done.

## Tags, summaries and chapters

Two models from Alibaba's [Qwen](https://github.com/QwenLM/Qwen3) family run on the phone with
[llama.cpp](https://github.com/ggml-org/llama.cpp)
([`article_metadata.dart`](../app/lib/article_metadata.dart)):

| Model | Size | What for |
|---|---|---|
| 0.8B | 563 MB | up to three tags for everything saved, in seconds |
| 4B | 2.7 GB | summaries, better titles, names for parts: minutes for a long article |

Of several articles that wait, all get their tags before the next summary is begun, unless you asked for
that one yourself.

A summary is minutes of the phone's whole effort, and the most the app asks of the battery. So one that
comes by itself waits for the charger, unless you turn that off in Settings; tags, and a summary you ask
for, do not. Android starts the work when the phone is plugged in, with the app closed too
([`SummaryWorker.kt`](../app/android_overlay/app/src/main/kotlin/app/tomevoice/tomevoice_spike/SummaryWorker.kt)).
Unplugged, it stops, and keeps the parts it has read.

They were picked by trying several on real articles in English and Greek. A smaller one for summaries
got people and arguments wrong too often to be worth its speed.

A small model makes things up, so its answers are held to the text:

- A name in a title or summary that the article never mentions sends it back. If it is still there the
  second time, that sentence goes.
- Tags are chosen from a list, yours first, and not invented.
- Quoted words are marked as quoted. An article that is mostly quotation is summarised as somebody's
  argument, and says whose.
- A summary you have edited, or a tag you have taken off, is never put back.

A long article with headings has its chapters already. One without gets a name for each part, written in
the same reading as the summary. The names are not read aloud, as the author did not write them.

The work goes on with the screen off, gives way while the voice needs the processor, and picks up at the
part it had reached if the phone stops it.

The side menu lists the articles being summarised, with how far the present one is, and any of them can
be cancelled there; it still gets its tags. What was cancelled is remembered, as an article's length and
nothing else. When most of the shorter ones are, the menu asks whether to summarise only longer ones by
themselves. It changes nothing without an answer, and the length can also be set in Settings.

## Translation

[DeepL](https://developers.deepl.com/docs) puts an article, or the words of a video, into English or Greek,
with a key from the reader's own account ([`deepl.dart`](../app/lib/deepl.dart),
[`article_translations.dart`](../app/lib/article_translations.dart)). Nothing is sent before there is a key
and a translation is asked for; then it is that article's words and its title.

The article is not changed. The translation lies over it, paragraph for paragraph
([`translated_text.dart`](../app/lib/translated_text.dart)), which is why your place, quotes and pictures
stay where they are when you go from one to the other. An article has one translation at a time; asked for in
the other language, the first is put aside and can be had again without DeepL.

It is asked for some 8,000 characters at a time, each lot kept as it comes: one that is stopped, or cut off,
goes on from there and pays for nothing twice. DeepL counts characters by the month, so the app asks what is
left first, and does not begin an article that would run out half way.

*Where it stops:* captions that a machine wrote down come out with gaps, and with mistakes where the captions
had them. The phone's own model did this at first. It was slow, half an hour for a long essay, and is no
longer used for it.

## The library

Articles come in faster than they are read, and shelves you must sort by hand do not last. The library is
laid out by where you are (To read, Started, Finished), and the first two by what a thing is
([`library_groups.dart`](../app/lib/library_groups.dart)): short things by length, papers by their site or
by an abstract, references and the way they cite, videos as such. Moving one paper to its group teaches the
app about its site.

It has two sides ([`library_sides.dart`](../app/lib/library_sides.dart)), Ideas and Literature, because a poem
does not sit well among essays. Each has pages of its own. A web novel is literature, and a new book goes by the
subjects in its own file ([`subjects.dart`](../packages/tomevoice_document/lib/src/subjects.dart)): "Whales --
Fiction" is a novel's, "Fiction -- History and criticism" is not, and one that says nothing, or both, goes to
Ideas. For the rest it is its reader's word: a tag cannot tell a poem from an essay on one, so what may be
literature is offered once, the books that say so ticked. What a reader has moved is never moved back.
Literature is not summarised, and a reading that was recorded is heard as it was recorded before any of the
app's voices reads it.

What you finish is history. What you want to have by you goes in the **anthology**, by hand, because that
is a judgement.

## Finding your way in a long piece

A quarter of an hour's reading and up has an overview at the edge while you scroll
([`article_overview.dart`](../app/lib/article_overview.dart)), like the one in code editors: each paragraph a
few fine lines, headings and pictures where they lie, what you have read darker. Far scrolling brings out the
headings' names. Both go away by themselves.

## From a computer

There is no app for the computer, and none is needed: [Instapaper](https://www.instapaper.com) has a button
for every browser, and a documented interface that a free account may use
([`instapaper.dart`](../app/lib/instapaper.dart)). What is saved there arrives when you open Anagnost.
Finished articles and quotes can go back the other way.

## Reading lists

A list of things to read is a file someone keeps online: a [JSON Feed](https://www.jsonfeed.org/version/1.1/)
each, and an OPML file that names several ([`reading_list.dart`](../app/lib/reading_list.dart)). Both are plain
formats that other readers take too, so a list is not made for this app alone. What a list can say beyond a
feed is under `_anagnost`, and every bit of it is optional: its sections in their order, and for each piece the
section it is in, where and when it came out, how long it is, whether it must be paid for or can be skipped, who
speaks for it, what it has done since (`whyItMatters`) and what there is to begin a book with (`wayIn`). A list and
a section can have a `shortTitle`, for where there is little room.

The lists are asked for as the app opens, at most every few hours, and only what has changed is sent
([`reading_lists.dart`](../app/lib/reading_lists.dart)). The last good copy of each is kept, so one that is broken
or out of reach is still there to read from. Nothing on them enters the library by itself. A piece that is added
is read from its own page, as a shared link is, and why it was on the list is kept beside it.

At the end of To read each list has a card with what comes next on it
([`reading_next.dart`](../app/lib/reading_next.dart)). How a list is laid out is told by the names of its sections:
weeks ("Week of 26 December"), numbered units, or themes. A week begins with a short piece, then what others speak
for, and ends with what can be skipped; units go in their own order; of themes, what is marked as a must comes before
the rest. The card goes on from the last piece you took, wherever that was, so passing over one needs no button, and
what was passed over comes round again at the end. What a list does not say is left out, not guessed at.

Lists of papers most often give arXiv's page about a paper, which has its abstract only. The whole of it is asked
for instead: the page arXiv makes of nearly every paper, or its PDF when there is none, with three seconds between
one request and the next, as arXiv asks of programs. Those pages are made by [LaTeXML](https://math.nist.gov/~BMiller/LaTeXML/),
which names every part of a paper, so its title, its writers and its short formulas are taken from where it says
they are ([`article.dart`](../app/lib/article.dart)).

*Where it stops:* some sites let only a browser in. Nothing is done to get round that: once a site has said no, its
pieces open in the app's own browser, where you see the page, answer what it asks, and save the article from there.
After a month the site is tried again. Of some others the page has only a summary; when what came is short, the
list says how many words there were.

## Quotes and backups

A quote is only yours if it outlives the app. Each article you quote from can have a plain file in a folder
you choose ([`quote_files.dart`](../app/lib/quote_files.dart)), for whichever notes app you use now or later.
The whole of an article can be copied as plain text too, under its title, its writer and its address
([`plain_text.dart`](../packages/tomevoice_document/lib/src/plain_text.dart)).

Backups go to a folder, to any WebDAV server, or both. On a server everything goes in a folder of its own,
named under the address before you save it. Nothing outside it is read, changed or removed.

## Greek

Greek is read by voices made for it, with a font whose letters, spaces and punctuation belong together, its own
speed, and capitals without accents as they are written. Its summaries may be in English, which the small model
writes better.
