# SkyWhisper

**Voice dictation for Mac: hold a key, speak, let go. The text, already cleaned up, appears where you are typing.**

[🇪🇸 Español](README.md) · [🇮🇹 Italiano](README.it.md) · 🇬🇧 English (this page)

---

## What it is

SkyWhisper is a Mac app with an icon in the menu bar and, by design, also its own window and an icon in the Dock. You use it in any other app: a message, an email, a document, the terminal.
All the speech recognition and the text clean-up happen **on your Mac**: your voice is not sent to any server.
It is free and its code is open, under the MIT license. It was created by Luca Parise (see “Created by Luca Parise”).

## What it does

- **Dictates into any app.** Hold the right ⌘ key, speak and let go: SkyWhisper pastes the text where your cursor is.
  Then it puts back on the clipboard whatever you had copied before.
- **Hands-free.** Tap the key twice to start recording without holding it; tap it again to stop.
  **Esc** cancels and nothing is pasted. An accidental tap that is too short is ignored.
- **Cleans up the text.** It removes filler words such as "eh" or "este" (measured on Spanish dictation; not all of them: "bueno" or "o sea" may stay, and so may "este" at the start of a sentence) and fixes punctuation, without answering what you say and without
  changing your words. To avoid making you wait, the clean-up has a time limit: when the Mac is very busy it may not finish in time, and then the text is pasted without being cleaned (in a test with a very loaded Mac, 0 of 30 dictations were cleaned). You can switch the clean-up off and edit its instructions.
- **Spanish, Italian and English.** It detects the language of each dictation by itself among those three.
- **Do you correct yourself while speaking?** If you say "at six, no, at seven", "at seven" is pasted.
- **Your own dictionary.** Add proper names and technical terms, plus any replacements you want: SkyWhisper applies them to every dictation. If you
  correct a word by hand, it can remember it.
- **A window of its own.** A *Library* of all your dictations (with search, copy, replaying the audio, and the raw text next to the cleaned one),
  dictionary, clean-up style, settings and an activity log.
- **It can start by itself when you turn on your Mac**, if you want, and you can change the dictation key.

## What it looks like

**Home: ready to dictate, with your day at a glance**

![Home: ready to dictate, with your day at a glance](docs/capturas/inicio-en.png)

**The pill while you speak**

![The pill while you speak](docs/capturas/pildora-escuchando-en.png)

**Library: all your dictations, with their audio and what was cleaned**

![Library: all your dictations, with their audio and what was cleaned](docs/capturas/biblioteca-en.png)

**Dictionary: words and replacements it learns from your corrections**

![Dictionary: words and replacements it learns from your corrections](docs/capturas/dic-reemplazos-en.png)

**Welcome: bring your data from WhisperMax in one step**

![Welcome: bring your data from WhisperMax in one step](docs/capturas/importar-whispermax-en.png)

*Screenshots taken with the app itself, using sample data.*

## Why it exists

SkyWhisper was born to dictate every day in Spanish, Italian and English, with three fixed ideas:

- **Everything on your Mac.** Speech recognition and text clean-up run locally: no server, no account, no telemetry.
- **No daily limit.** It does not depend on an online service, so there is no dictation quota that runs out.
- **Free and open.** The code is here: you can read it, build it and change it (MIT license).

It is shared so that other people who dictate every day can use it and, if they already use WhisperMax, bring over what they have already done (their dictionary and their history) without starting from zero.

## Coming from WhisperMax?

You can bring into SkyWhisper what you have already built in WhisperMax. It is inside the app itself: there is nothing else to install and no commands to type.

**What it brings**

- **Your dictionary:** the replacements and the vocabulary words. It only adds: what SkyWhisper already had is not overwritten, and a repeated word goes in only once.
- **Your cleanup instruction**, saved and **not turned on** (you can use it from *Style*). It is only saved if SkyWhisper did not have one.
- **Your history:** the text of all your dictations, with their date and duration. The duration is the real one for the dictations whose audio is brought; for the others, the one WhisperMax noted is kept.
- **Your audio, if you want:** the checkbox is off by default. Before bringing it, the app tells you how much space it takes and how much free space you have; if it does not fit, it does not bring it.

**What it does not bring**

- Your access key and your WhisperMax session: they live in your Mac's Keychain and SkyWhisper does not read it.
- Your key, your cleanup turned on and the position of the pill (the floating bar that appears while you dictate): what you have in SkyWhisper does not change.
- The recordings WhisperMax saved without getting to transcribe them (the preview tells you how many there are; they are not transcribed) and the audio whose duration does not match its dictation.

**How to do it**

1. Install SkyWhisper (see “How to install it”). If your Mac has WhisperMax's data folder (`~/Library/Application Support/WhisperMax/`), the welcome window offers it on its last step with the button **“Bring my data from WhisperMax”**. Later, the same thing is in *Settings → WhisperMax data*.
2. Press the button. SkyWhisper **looks first**, without changing anything, and shows you the figures for each part.
3. Tick what you want to bring and press **Bring**. Leave SkyWhisper open until it finishes.
4. Read the summary: what went in, what was already there and what could not be brought. Each part goes in whole or not at all.

**With your Claude Code (optional)**

If you use Claude Code, you can ask it to do this with you. Copy and paste this message:

```text
I want to move from WhisperMax to SkyWhisper on this Mac without losing anything. Do it from start to finish and explain each step in plain words.
1. Check that this Mac works: Apple chip (M1 or later), macOS 14 or later and at least 5 GB free. If anything fails, stop and tell me.
2. Read the page at https://github.com/lucaparise04/skywhisper-app, especially "Coming from WhisperMax?", and follow those steps exactly.
3. First of all, back up ~/Library/Application Support/WhisperMax/ to a new folder on my Desktop. Do not write, move or delete anything inside the WhisperMax folder, and do not read the Keychain.
4. Download the installer from https://github.com/lucaparise04/skywhisper-app/releases/tag/v0.1.0, check its fingerprint with the .sha256 file next to it and help me install it in Applications.
5. Open it and guide me through the welcome: I grant the permissions (Microphone, Accessibility and Input Monitoring) myself; you tell me where to click. On the last step, have me press "Bring my data from WhisperMax" and read me the preview numbers before bringing anything.
6. Check that everything arrived: compare the numbers in the final summary with the preview and tell me.
7. When I confirm SkyWhisper dictates well, quit WhisperMax with "Quit WhisperMax" and, if it is in Login Items, remove it from there. Do not uninstall it: that is my call.
```

**Good to know**

- **WhisperMax is not touched.** SkyWhisper works on a copy of its files, never writes in its folder and does not open its Keychain. You can repeat it whenever you like: the second time it adds nothing.
- **Audio and the 30 days.** On a new installation, SkyWhisper keeps audio for 30 days; so when bringing, **only the audio from the last 30 days comes in** and the summary counts the rest. The text of **all** your dictations always comes in. If you want to bring all the audio, choose “Forever” in *Settings → Saved audio* **before** bringing.
- **WhisperMax stays open and uses the same key (right ⌘).** If you dictate with both open, the text is pasted twice. To close it: its menu bar icon → **“Salir de WhisperMax”** (that is what its Quit item is called in its interface). If your SkyWhisper key is a different one, they do not clash. When it finishes bringing, the app reminds you of this.
- **Login Items.** From what we saw in version 0.1.3, WhisperMax does not add itself to *System Settings → General → Login Items*. If you put it there, remove it from that list so it does not open when the Mac starts.
- **If something does not fit,** nothing is touched: with data from a WhisperMax version SkyWhisper does not understand, or if WhisperMax was writing at that moment, the app tells you and brings nothing half-done.

**What was tested and what was not.** With an invented WhisperMax of 1,200 dictations and with a read-only copy of a real WhisperMax (about 10,000 dictations), 100 % of the replacements, the words (by key) and the history went in; repeating it added nothing and the WhisperMax folder stayed identical, file by file. **Not tested:** WhisperMax versions other than 0.1.3; macOS 14, 15 and 26; the “WhisperMax is still open” notice with the real app open (it was tested with a simulated detection); what its Quit item is called in other macOS languages; the button with a real click on the window (the screens were tested without a window).

## What you need

| | |
|---|---|
| **Mac** | With an **Apple Silicon chip** (M1 or later). It does not run on Intel Macs. |
| **macOS** | **14 (Sonoma)** or later. Tested on macOS 27; macOS 14, 15 and 26: **not tested** yet. |
| **Disk space** | About **4.8 GB** free in total, including a 0.5 GB margin: the app (0.4 GB) and the models, the voice (1.6 GB) and the text cleanup (2.3 GB). Before downloading them, the welcome window requires **4.4 GB free on top of the app**: the 3.9 GB of models plus a 0.5 GB margin. On a Mac with **8 GB of memory or less** SkyWhisper uses *Light mode*: it downloads only the voice (the welcome window requires 2.1 GB free on top of the app, about 2.5 GB in total) and tidies the text with rules; the full cleanup is optional. On a real 8 GB Mac: **not tested**. |
| **Internet** | Only **the first time**, to download the models. Afterwards SkyWhisper also works offline. |
| **Microphone** | The Mac's own, or that of headphones or AirPods. |

For now SkyWhisper is only for Macs with an Apple chip; a Windows version is being prepared (no date yet).

## How to install it

The downloads are in the *Releases* section of this repository: <https://github.com/lucaparise04/skywhisper-app/releases>.

1. **Download** `SkyWhisper-<version>-arm64.dmg` (about 90 MB) of the latest version and check that it arrived whole (see “Check the download” below).
2. **Open the `.dmg` and drag SkyWhisper into the Applications folder** (`/Applications`) in that same window. Install it there and do not run it from the `.dmg` or from another folder: in Applications only an administrator can change its files. The `.dmg` also holds a "First time" guide in Spanish, Italian and English.
3. **Open it from Applications.** The first time, macOS will say it cannot verify it *("Apple could not verify that SkyWhisper is free of malware")*.
   That is expected: the app is **not notarized by Apple**, because notarization requires a paid developer account and SkyWhisper is a free project.
   To open it anyway (only once):
   - **macOS 15 or later:** *System Settings → Privacy & Security*, scroll to *Security* and click **"Open Anyway"** next to SkyWhisper; enter your password if asked.
     The button only appears after you try to open the app, and stays available for about an hour: if you don't see it, open SkyWhisper again and retry.
   - **macOS 14 (Sonoma):** hold Control and click SkyWhisper → **Open** → **Open**. (Or the same System Settings path as above.)
   - If SkyWhisper asks you to move it to Applications, do so and open it again from there.
   > **Not tested:** these steps follow what Apple documents for each version; they have not yet been tried on a real Mac running macOS 14, 15 or 26.
4. **The welcome window** (six steps) does the rest: it checks that your Mac is suitable (Apple chip, macOS 14 or later, free space), **downloads the models** (SkyWhisper connects to Hugging Face, to `huggingface.co` and its download network `*.hf.co`, only to download the models, and after that it doesn't use the internet; you can pause, resume and go on to the next step while it downloads),
   guides you through the **three permissions**, lets you choose **your dictation key** and **try a dictation** before closing. You can reopen it any time with *Getting Started…* in the menu bar.

**Check the download.** A `.sha256` file is downloaded with the `.dmg`: it is its fingerprint (SHA-256). The same sum is written in the release notes and in [CHANGELOG.md](CHANGELOG.md), and all three must match. To check that the file arrived whole, open Terminal in your downloads folder and type `shasum -a 256 -c SkyWhisper-<version>-arm64.dmg.sha256`: it must answer "OK".

## The three permissions (and why they are needed)

macOS protects the microphone and control of the computer, so SkyWhisper has to ask you for three permissions. **You grant them yourself, one by one**, in
*System Settings → Privacy & Security*. If one is missing, the app tells you which and takes you to the right page with a button.

1. **Microphone** — to hear your voice while you hold the key. The microphone opens **only while you hold the key** and is never left open in the background.
2. **Accessibility** — to **paste** the text into the app you are typing in and to **cancel with Esc**. Without it, SkyWhisper would understand what you say but could not write it for you or cancel with Esc.
3. **Input Monitoring** — to notice when you press **the dictation key** (right ⌘), even while you work in another app. It is a *listen-only*
   permission: with it the app cannot press keys for you, and it does not save what you type to disk.
   > What we know and what we don't: the program receives the keys you press in order to recognize the dictation key, Esc and combinations with the dictation key, and keeps the last 256 key presses in memory (not on disk) to spot faults. Apart from downloading the models, the app has no code that uses the network.
   > All of this is what the code says: **we have not measured it** with an independent instrument.

You can withdraw any of these permissions whenever you like, in the same macOS settings.

## How to use it

| Gesture | What happens |
|---|---|
| Hold **right ⌘**, speak, let go | The text is pasted where the cursor is |
| **Double tap** on right ⌘ | Hands-free: records until you tap it again |
| **Esc** (while recording) | Cancels: nothing is pasted |
| Right ⌘ + another letter (for example ⌘C) | Does not record: your shortcuts work as always |
| A very short accidental tap | Ignored |

In password fields, and wherever macOS turns on *secure input*, SkyWhisper does not paste and tells you so.

## Privacy: your voice does not leave your Mac

- Speech recognition and text clean-up use **models that run on your Mac**. The program that runs them starts inside a macOS area
  (*sandbox*) with **network access blocked**.
- The app has **no telemetry and no accounts**: nobody knows you use it.
- The network is used **only to download the models** during installation, from Hugging Face (`huggingface.co`) and its download network (`*.hf.co`: the download is redirected there).
- Your data stays in the folder `~/Library/Application Support/SkyWhisper/`: settings, dictionary, history (an SQLite database) and the audio of your dictations.
  **On a new installation the audio is kept for 30 days**; in the settings you can choose 90 or 7 days, forever or never. After that period the audio is deleted; the text stays.
- **The package checks itself.** Before starting the speech engine, the installed app checks the signature seal of its own package: if someone changed a file, it does not start it and tells you on *Home*. **Limit:** it does not protect against someone replacing the whole app with another one signed with a different certificate; that is why you should download it only from this repository and install it in Applications. It was tested with the real engine and 6 tampered packages (all 6 stopped); **not tested** with the whole app starting up.
- To erase everything, use the uninstall from the app (see "Uninstall"): doing it by hand leaves leftovers.

## Frequently asked questions

**Does it work without internet?** Yes, after the first launch. The network is only needed to download the models.

**Why does macOS say it cannot verify the app?** Because it is not notarized (see "How to install it"). The source code is in this repository.

**Can I change the key?** Yes, in the settings. The default key is right ⌘.

**Does it paste into odd apps too?** It pastes by simulating ⌘V, so it works in apps that accept "Paste". If an app does not accept it, the text is still kept in the Library.

**Does it wipe my clipboard?** No: it copies the text, pastes, and puts back on the clipboard whatever was there before.

**The text comes out wrong.** Add the word to the *dictionary* or correct it: SkyWhisper can learn from the correction. If you think it is a defect, open an issue (below).

**What language is the interface in?** In **Spanish, Italian or English**, following your Mac's language (the first one in your language list that SkyWhisper has). If your Mac is in another language (French, German…), the interface is in English. There is no selector inside the app: change the Mac's language or, for SkyWhisper alone, use *System Settings → General → Language & Region → Applications* (the latter: **not tested**). The language of **what you dictate** is a different thing: SkyWhisper recognizes it by itself among Spanish, Italian and English, or among those you pick in *Style → My languages*.

**Can I use it on an Intel Mac?** No: the speech models use the Apple Silicon chip.

## Update

SkyWhisper **does not update itself** and does not look for versions on the internet. To update:

1. Download the new version's `.dmg` from *Releases*.
2. Quit SkyWhisper (menu bar → *Quit SkyWhisper*), open the `.dmg` and drag SkyWhisper into Applications, **replacing** the old one.
3. Open it. Your settings, dictionary, history and audio, and the **models already downloaded**, stay as they were in `~/Library/Application Support/SkyWhisper/`: there is nothing to download again.

If a new version changes how data is stored, SkyWhisper first makes a copy in the `respaldos` folder inside its data folder; data written by a version newer than the app is never touched.

**Permissions.** Every version is signed with the same certificate, so macOS should keep the three permissions. We checked it with two different builds signed the same way (the signature, which is what macOS compares, came out identical); **we have not tried it on a real macOS**.
If a permission is missing after updating, the app tells you: grant it again in *System Settings → Privacy & Security*.

Version 0.1.0 **does not have *Check for Updates***: you update by downloading the new version from *Releases*, as above.

## Uninstall

**From the app itself (the only way that removes everything):** *Settings → Uninstall → "Uninstall SkyWhisper…"*. The dialog shows, with sizes, what is removed from your user folder: the models, your dictations and history with their audio, settings, dictionary and logs, preferences, caches, opening when the Mac starts, and the app (to the Trash). You get:

- **"Remove everything"**, or **"Remove only the models"** (to get space back; when you open the app again, the welcome window helps you download them);
- a checkbox **"Keep my dictations and history"**, which leaves them in their folder in case you install it again;
- a checkbox **"Also remove my SkyWhisper permissions"**; if you leave it unticked, the permissions (Microphone, Accessibility and Input Monitoring) stay in the list under *System Settings → Privacy & Security* and you remove them from there.

We tried it on a test user folder: 28 SkyWhisper files before and 0 after, and the folder was left as it was before the first opening. **Not tested:** the remove-permissions checkbox on a real Mac.

**By hand**, if you prefer:

1. Quit SkyWhisper from the menu bar.
2. Drag **SkyWhisper** from the Applications folder to the Trash.
3. To also delete your data and the models (several GB): drag the folder `~/Library/Application Support/SkyWhisper/` to the Trash.
   Open it from Finder with **Go → Go to Folder…** and paste that path.
4. **What is left by hand.** Even if you do steps 1 to 3, these leftovers stay outside that folder (the uninstall from the app removes them; to remove them yourself, in Finder with **Go → Go to Folder…**):
   - `~/Library/Preferences/com.scalasai.skywhisper.plist` (preferences);
   - `~/Library/Caches/com.scalasai.skywhisper` (caches);
   - `~/Library/Saved Application State/com.scalasai.skywhisper.savedState` (window state);
   - `~/Library/Logs/SkyWhisper` (logs) and, if they exist, `~/Library/HTTPStorages/com.scalasai.skywhisper` and the crash reports `SkyWhisper-…` in `~/Library/Logs/DiagnosticReports`;
   - if you turned on "open at login", its entry in *System Settings → General → Login Items* (switch it off before deleting the app).

   They are a few small files: in one of our tests an app cache weighed 2.2 MB. **How we know:** the list comes from the uninstaller's code; in a test user folder, with no screen, the app created nothing outside its data folder, so these leftovers **have not been measured on a real Mac**.
5. Optional: in *System Settings → Privacy & Security* remove SkyWhisper from the Microphone, Accessibility and Input Monitoring lists.

## Report a problem or ask for something

Open an issue in the **Issues** section of this repository: there are two ready-made forms, one for bugs and one for ideas. Never attach
audio or personal text. For security matters read [SECURITY.md](SECURITY.md).

## For developers

- [docs/CONSTRUIR.md](docs/CONSTRUIR.md) — how to build and test the app (in Spanish).
- [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md) — how it is made (in Spanish).
- [CONTRIBUTING.md](CONTRIBUTING.md) — how to contribute (in Spanish).
- [CHANGELOG.md](CHANGELOG.md) — what changes in each version (in Spanish).
- [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) — the third-party software, models and typeface, with their licenses (the same list is also inside the app and the `.dmg`, with the links adapted to that folder; it is not the same file byte for byte).

## Created by Luca Parise

SkyWhisper was created by Luca Parise.

- Instagram: <https://www.instagram.com/lucaparise.ai/>
- LinkedIn: <https://www.linkedin.com/in/lucaparisesarmiento>
- GitHub: <https://github.com/lucaparise04>

**Do you have a company?** Scalas AI automates business processes with artificial intelligence: <https://scalasai.com>

## License

SkyWhisper is published under the **MIT license** ([LICENSE](LICENSE)): Copyright (c) 2026 Luca Parise.

**The brand.** The name “SkyWhisper” and its icon are not covered by the MIT license (see [TRADEMARK.md](TRADEMARK.md)): a modified version must carry a different name and a different icon.

The third-party components SkyWhisper uses keep their own licenses: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
