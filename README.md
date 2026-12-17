<div align="center">

<img src="Resources/icon.png" width="128" alt="Reprinto app icon">

# Reprinto

**Keeps a copy of everything you print on your Mac, ready to print again.**

A tiny, native menu bar app for macOS. Pure Swift. Zero idle CPU.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20·%20latest%20macOS-blue)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-native-black)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
![Download](https://img.shields.io/badge/download-320%20KB-brightgreen)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

[**⬇ Download Reprinto**](../../releases/latest)

<img src="Resources/screenshot.png" width="820" alt="Reprinto history window listing recent prints with date, document, printer and pages">

</div>

---

## Printed it, then lost it?

You printed a form from a website that's gone. You edited a document, printed it, closed without saving. You need that boarding pass again.

macOS already passes every print through its print queue (CUPS), but it hides the files in a folder only root can read and deletes them soon after.

Reprinto saves a copy of each print the moment it reaches the queue, names it properly and files it by year and month:

```
Documents/Reprinto/
└── 2026/
    ├── 11 November/
    │   └── 28 Nov 2026 09.15 Tax form.pdf
    └── 12 December/
        ├── 17 Dec 2026 14.32 Invoice 42.pdf
        └── 17 Dec 2026 14.42 Boarding pass.pdf
```

## Why Reprinto

- 🖨️ **Reprint in one click.** The print dialog opens with the original printer already picked.
- 🕘 **History.** The last 10 prints sit in the menu bar. A small window lists all of them with date, printer and pages, and you can search it.
- 📂 **Show in Finder.** Every print is a normal PDF in **Documents › Reprinto**, sorted into year and month folders.
- 🛟 **Saves what's already there.** On first launch it takes back whatever macOS still has in its print queue. Older jobs it can't recover still show up in the history with their name and date.
- 🧹 **Never fills your disk.** Pick how long to keep prints (1 month to forever) and a size limit (500 MB to no limit, 1 GB by default). Past a limit the oldest prints move to the Bin, so you can still get them back.
- 🔄 **Updates itself.** Once a day it looks for a new version, asks you, installs it and restarts. Your prints, history and permissions stay.
- 🪶 **Featherweight.** Nothing runs while you're not printing. macOS wakes the helper only when something goes into the print queue.
- ⚡ **Native everywhere.** Universal binary for Apple Silicon and Intel, macOS 14 Sonoma and newer.
- 🧑‍💻 **About 1,000 lines of Swift 6.** The part that runs as root is under 100 lines, only copies files and parses nothing. Easy to audit.
- 🔒 **Private.** No analytics, no accounts. Its only network request is the daily update check. Your prints stay on your Mac.

## Install

### Option 1: one command (recommended)

Paste this in **Terminal**:

```bash
curl -fsSL https://raw.githubusercontent.com/dvavatsioulas/Reprinto/main/Scripts/install.sh | sh
```

It downloads the latest release, checks its signature, puts Reprinto in **Applications** and opens it.

### Option 2: download it yourself

1. [Download the latest release](../../releases/latest), unzip it and drag **Reprinto** to **Applications**.
2. Open Reprinto. macOS says it **could not verify** the app. Click **Done**.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

> **Why the warning?** Reprinto is free and open source and isn't sold through Apple's paid developer program, so macOS asks you to confirm apps downloaded with a browser. Prefer Terminal? `xattr -cr /Applications/Reprinto.app` does the same as step 3.

### Then

1. Click **Turn On Reprinto…** and enter your password. This installs the helper that copies prints out of the print queue.
2. Allow access to **Documents** when macOS asks. That's where your prints are saved.

## How it works

```
CUPS print queue (/var/spool/cups, root only)
        │  launchd starts the helper whenever the queue changes
        ▼
ReprintoHelper (root, ~100 lines) ── copies new files ──▶ /Library/Application Support/Reprinto/Inbox (yours)
                                                                   │
Reprinto (you) ◀── reads the job details, names and files the PDF ─┘
        ▼
~/Documents/Reprinto/<year>/<month>/<date time name>.pdf
```

For every print, CUPS keeps a **control file** (`c00042`, the job's name, owner, printer, time and pages in binary IPP) and the **document** itself (`d00042-001`, almost always a PDF on a Mac). The helper copies both into an inbox that belongs to you. It goes through the inbox's file descriptor and refuses symlinks. Reprinto then reads the control file, gives the document a proper name and moves it into your archive. History is kept in `~/Library/Application Support/Reprinto/history.json`.

## FAQ

#### Does it save prints from every app?

Yes. Anything that goes through the macOS print system, from any app or browser, to any printer, including virtual printers like PDFwriter. The **PDF › Save as PDF** button in the print dialog skips the print queue, so those aren't saved (you already have that file).

#### Will the archive fill up my disk?

No. By default Reprinto keeps up to 1 GB of prints, which is a few thousand ordinary documents. When a new print takes it over the limit, the oldest prints move to the Bin and leave the history. The newest print always stays. Change both limits in **Settings…** from the menu, which also shows how much space the archive uses.

#### Why does it need my password?

Only macOS's print system (root) can read the print queue. Turning on Reprinto installs a small helper that runs as root, copies new print files into a folder that belongs to you, and does nothing else. It's under 100 lines, so you can read all of it in [Sources/ReprintoHelper/main.swift](Sources/ReprintoHelper/main.swift). Reprinto itself runs as you.

#### Can it get back things I printed before installing it?

Sometimes. macOS keeps some print files for a while. Reprinto saves whatever is still there when you turn it on. For older jobs you'll see the name and date, but not the file.

#### I share my Mac with others. Whose prints are saved?

Everyone's. The helper copies every job in the print queue. That's why turning it on needs an administrator password: an admin can read the print queue anyway.

#### How do updates work?

Reprinto checks for a new version once a day. When there is one, it asks you first, then installs it and restarts. You can also choose **Check for Updates…** from the menu. It installs only versions signed by the same developer. Your password is needed again only when an update brings a new helper.

#### How do I turn it off or uninstall it?

Uncheck **Enable Reprinto** at the top of the menu. It removes the helper. Your saved prints stay in **Documents › Reprinto**. Then drag the app to the Bin.

#### Does a reprint get saved again?

Yes. A reprint is a new print, so it shows up as a new entry.

## Build from source

Needs only the Xcode Command Line Tools (`xcode-select --install`):

```bash
Scripts/build.sh   # writes build/Reprinto.app
Tests/run.sh       # end-to-end test with a fake print queue, no root needed
Scripts/make-screenshot.sh  # renders Resources/screenshot.png with made-up prints
```

Releases are signed with a key kept outside the repo (`Scripts/make-signing-key.sh` creates it once), so installed copies accept them as updates. `Scripts/release.sh` sets the version, tests, builds, tags and publishes the release on GitHub.

```bash
Scripts/release.sh <version> [notes.md]
```

---

<sub>Made by **Dimitris Vavatsioulas** · MIT · Keywords: recover printed files Mac, print history macOS, save copy of every print, reprint document Mac, CUPS spool files, find a document I printed.</sub>
