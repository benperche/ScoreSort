# Release notes — next release (draft)

_Draft for the next release after 1.11.0. Keep adding to this as more changes land._

## ✨ General Improvements

- **Open PDFs straight into ScoreSort from Finder.** Right-click a PDF, image or folder and choose **Open With ▸ ScoreSort**, or drop it on ScoreSort's Dock icon. Several files or a folder go to Combine (or to Stamp or Rename if that's the tab you're on); a single PDF goes to the tab you're on if it can take it, or ScoreSort asks whether to split, rotate, stamp or combine it. ScoreSort never becomes your default PDF app.
- **ScoreSort works much better with VoiceOver.** 

## 🔗 Combine PDFs

- **Presets understand combined parts.** A part like **Flute Oboe** now gets copies for both the flutes and the oboes in your preset when the music has no separate oboe part. If there is a separate Flute part, Flute Oboe covers just the oboes. The row is tinted blue so you can see ScoreSort made the call. **Tuned Percussion** also counts as your preset's Mallet Percussion.
- **US Letter and Tabloid paper.** In North America, pictures, blank pages, booklets shrunk onto one sheet and the two-sided test sheet now come out on Letter instead of A4. ScoreSort follows your printer's paper (or your region) automatically; to choose, go to **Settings ▸ Combiner ▸ Paper size**. 

## ✂️ Split PDF

- **Suggest Splits.** For a PDF holding several parts, press **Suggest Splits** and ScoreSort reads the top of every page, works out where each part starts and what it's called, and shows you its suggestion to apply or dismiss. The reading happens on your Mac; nothing is sent anywhere.
- **Quicker when parts change length.** Press **1–9** in Step 1 to set the stride (pages per file), then **R** to use it from the page you're on. So where a set goes from 2-page to 3-page parts, it's just **3**, **R**. 
- **More part names to pick from when naming split parts.** Start typing and the list now offers **Flute Oboe**, **F Horn**, **Eb Horn**, **Tuned Percussion** and **Vocal**.
- **Naming split parts shows each part's name straight away.** The preview beside each name now tries to scroll automatically to where it thinks the part name is, rather than showing a blank part of the page.
- **Saving a split no longer freezes ScoreSort on big scans.** A progress bar shows each part as it's saved, and you can cancel part-way.

## 🏷️ Rename Files

- **More instruments recognised in score order**: Contra-alto Clarinet, Flugelhorn, Sousaphone, Bass Guitar, Synthesizer, Vocal and Choir (now in band and orchestra order, not just jazz), flex-band parts (Part 1 to Part 5), and Conductor, which is numbered 00 like the score.
- **Undo Rename.** Renamed a folder of parts and wish you hadn't? **Undo Rename** on the finished screen (or **Actions ▸ Undo Last Rename…**) puts every file back under its old name and removes any section folders the rename made. It works for a whole batch of folders, for Bulk Rename, and after quitting ScoreSort. Files you've moved or renamed since are left alone and listed.
- **Suggest Names in Bulk Part Rename.** Got a folder of scans called “Scan 01”, “Scan 02”…? Press **Suggest Names** and ScoreSort reads the part name at the top of each file and fills it in. Names you've typed are kept, any it can't read are left blank, and each page is shown beside its name so you can check it. The reading happens on your Mac.
- **Better part-name suggestions in Bulk Part Rename.** They now match Split PDF's: each instrument is listed once rather than in several spellings, and rare ones (**Contra-alto Clarinet**, **Bass Saxophone**) are offered when you start typing them instead of coming up as the next part every time.

## 🔄 Rotate Pages

- **The Rotate buttons stay put as you rotate a page**, so you can click the same one repeatedly to turn a page round. The page previews are a little bigger too, and the "Base rotation" label no longer wraps across three lines.

## 🐞 Fixed

- **The page and its labels change together in Split PDF.** Moving quickly through a big scan, "split marker" could appear while the previous page was still showing. ScoreSort now gets the pages around you ready in advance, and if one isn't ready yet, the old page fades so you can't mistake it for the new one.
- **Edit ▸ Undo and Redo work in Split PDF.** ⌘Z and ⇧⌘Z already undid splits, skips and suggested parts, but the menu items stayed greyed out.
- **You can give the score or conductor's part a number of your own.** In the numbering step of Split PDF and Bulk Part Rename, a number typed for it was ignored and it stayed at 00, though the other parts moved down to make room.
- **Your own wind band order is used as soon as ScoreSort opens.** If you'd changed the instrument order file by hand, Rename kept using the built-in band order until you switched to another ensemble and back.
- **The menus work during a Bulk Part Rename.** **Actions ▸ Undo Last Rename…** was greyed out after one, and the File menu's items acted on the Score Order Sorter instead.
- **⌘⌫ is safe while you're typing a name.** It now deletes the text back to the start of the line, as it does elsewhere on your Mac. In Split PDF's naming step it used to clear the whole file.
- **⌘⌫ clears again.** In Split PDF it skipped the current page instead of clearing the file, and in Combine and Rename it removed the selected files instead of clearing the list. **File ▸ Clear** (⌘⌫) now clears on every tab, and **Delete** on its own still skips or removes, as before.
- **Your presets and stamps are protected if their file is ever damaged.** ScoreSort used to start again from an empty list, and the next change you made wrote over the old file. It now keeps the old file beside the new one, loads everything it can still read, and tells you where the copy is. It also tells you if saving them fails. The Renamer's instrument order has the same protection.
- **If a stamp can't be put on a PDF, ScoreSort now says so** instead of saving the file without it and reporting success. This applies to the Stamp tab (where Replace leaves the original alone), stamped Combine and Split output, and AI assistants. It mostly happens with password-protected PDFs.
- **Rotate Pages says why a save failed**, for example that the folder is read-only, instead of just "Failed to save rotated PDF".
- **Split PDF offers Split Double Pages again after Swap with Next or Fix Booklet Order.** Using either one stopped the next scan you opened from being offered for splitting (or showing the A3 hint), even an obvious two-page scan.
- **AI assistants are told correctly what "blank pages" does when combining.** It adds a blank page after parts with an odd number of pages in ordinary (single-page) output; the description said it was for booklets, where it does nothing, because booklets always start each part on a fresh sheet.
- **AI assistants can no longer write over the PDF they're working from.** When stamping, splitting or cutting scans, ScoreSort could replace the original if its name differed only in capitals (`Part.PDF` and `Part.pdf`), or was reached through a shortcut folder. It now always refuses.
- **Swap with Next keeps a skipped page skipped.** In Split PDF, if you'd skipped a page and then swapped it with the next one (S), the skip stayed in place and the other page was left out instead. The skip now moves with the page.
- **Landscape parts stay landscape in Combine PDFs.** A landscape picture (a scan or phone photo) now becomes a landscape page instead of shrinking into the middle of a portrait one, and a phone photo comes out the way you took it rather than on its side. Blank pages match the part next to them. When you print a set that's mostly landscape, the paper turns landscape, and any page the other way round is turned to fill the paper instead of printing small, just as Preview prints it. The same goes for pictures in the Stamp tab.
- **Photos and scanned images print sharply.** Pictures added to Combine or Stamp (JPEG, PNG, HEIC and so on) were turned into pages at about 72 dots per inch, so scans came out blurry when printed. They now keep their full detail.
