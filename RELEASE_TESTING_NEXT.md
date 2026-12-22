# Testing checklist — next release (after 1.11.0)

_62 commits since 1.11.0. Every item below comes from a change in that range. Tick as you go._

**Who checks it**
- **auto**: covered by the test suite (765 tests, also run by CI).
- **Claude**: checked by Claude on this Mac; the result is noted.
- **Ben**: needs you: real printers, Finder, VoiceOver, the Claude app, or judging how it looks.

Real files to use: `TEMP Scan Tests/Ebony Ben Scans` (hand-copied scans), `TEMP Scan Tests/Copley - Shea Butter Suite`, and your usual band folders.

---

## 1. Split PDF — the most-changed tab (big internal rewrite, #15)

Everything in Step 1 now goes through one new model, so check that the everyday flow still works, not just the new features.

### Everyday flow
- [x] **Ben** Open a printed multi-part PDF. Split it with the keyboard (arrows, `,` `.`, Space, S), skip a page, undo/redo (⌘Z / ⇧⌘Z), then go through Step 2 → Step 3 → save.
- [x] **Ben** Open a second file over the first: everything resets (splits, skips, names).
- [ ] **Ben** Clear (⌘⌫, File ▸ Clear, or the Clear File button) and drop a new file in. (⌘W closes the window, as in any Mac app.) ⌘⌫ must clear, not skip the page; plain ⌫ still skips. Same in Combine (⌘⌫ clears the list, ⌫ removes the selected files) and Rename.
- [ ] **Ben** An A3 two-up scan: the Split Double Pages offer appears. Apply it, then split and save.
- [ ] **Ben** **Swap with Next** (S) and **Fix Booklet Order**: the splits and names stay put. Then open another two-page scan: the Split Double Pages offer still appears (the bug fixed in this release).
- [ ] **Ben** A PDF with bookmarks: the bookmarks sheet still offers to split by them.
- [ ] **Ben** Stamp menu on Split's output still stamps every part.
- [ ] **Ben** **Swap with Next keeps skips (#37, fixed):** skip a page (Page mode), press S on it: the same page is still skipped in its new place, and the page that moved up isn't.

### Saving big scans (#34)
- [ ] **Ben** Split a large scan (the 40 MB one): a progress bar shows each part, ScoreSort doesn't beachball, and the parts are right.
- [ ] **Ben** Cancel part-way: the parts already saved are kept, and the message lists the ones that weren't.
- [ ] **Ben** Step 1 previews of a big scan scroll smoothly (pages are now drawn in the background).

### Suggest Splits (new, #17)
- [ ] **Ben** `Ebony Hn Trumpets.pdf`: Split Double Pages first, then **Suggest Splits**. Progress shows, the list shows parts and names, Apply sets them, and ⌘Z undoes all of it in one go.
- [ ] **Ben** Cancel while it's reading: nothing changes.
- [ ] **Ben** Run it on an **uncut** double-page scan (Ebony Rhythm): it says the pages look side by side before reading. **Split Double Pages…** (Return) opens the cutting sheet; **Read Anyway** reads them as they are; Cancel does nothing. On the cut pages, or a landscape A4 part, it doesn't ask (#40).
- [ ] **Ben** A single-part file (e.g. `02 Ebony Alto 1.pdf`): one clear message, nothing applied.
- [ ] **Ben** A printed (typeset) multi-part PDF of your own: how good are the suggestions?
- [ ] **Ben** Is "Suggest Splits" with its icon clear in the toolbar? Is it in **Actions ▸ Suggest Splits…**?
- Claude's results on the Ebony scans (command line, same code): see section 9.

### Step 2 naming
- [ ] **Ben** Each preview opens at its part name, not a blank corner. The pan arrows move every row together; Reset returns each row to its own name; the small overview map matches.
- [ ] **Ben** The new names are offered as you type: Flute Oboe, F Horn, Eb Horn, Tuned Percussion, Vocal, Flute/Piccolo, Bb Clarinet, Part 1, Conductor, Sousaphone…
- [ ] **Ben** Bulk Rename's naming rows (same view) also open at the part name.

## 2. Combine PDFs

The tab's code was split into several files, so run the everyday flow once.

- [ ] **Ben** Everyday: add files, apply a preset, Create PDF, Print, Open in Preview. Bookmarks (table of contents) are present in the saved file, with and without a stamp, and as a booklet.
- [ ] **Ben** **Combined parts:** a set with *Flute Oboe* and no separate oboe part gets copies for both flutes and oboes in the preset (blue-tinted row). Add a separate *Flute* part: Flute Oboe now covers just the oboes. *Tuned Percussion* counts as Mallet Percussion.
- [ ] **Ben** **Paper size:** Settings ▸ Combiner ▸ Paper size. On A4 nothing should change. Try Letter: images, blank pages and booklet sheets come out Letter/Tabloid, and the booklet menu wording changes.
- [ ] **Ben** **Landscape parts (#39):** add two landscape A4 PDFs, a portrait part and a landscape phone photo, with Add Blank Pages on. Create PDF: the landscape parts, the photo and their blank pages are landscape. Print (save as PDF from the dialog, or print one sheet): the paper is landscape, and the portrait part is turned to fill it, not printed small. A booklet of landscape parts still prints on landscape paper as before.
- [ ] **Ben** **Images print sharply:** add a phone photo or scanned JPEG, print it or zoom in Preview. It should be crisp, not 72 dpi.
- [ ] **Ben** **Single-sided booklet print** doesn't ask for two-sided (it's a hint only; the print dialog may still override it).
- [ ] **Ben** **Moved files:** add a file, move it in Finder, then Create PDF. It's still found. Move one to the Bin: you're told it's missing.

## 3. Rename Files

- [ ] **Ben** **Undo Rename:** rename a folder, press Undo Rename on the finished screen. The names come back and any new section folders go. Also try **Actions ▸ Undo Last Rename…** after quitting and reopening, and after a Bulk Rename.
- [ ] **Ben** Undo after you've moved one of the renamed files: that file is left alone and listed.
- [ ] **Ben** **Settings ▸ Renamer order is saved:** change the order, Save, quit, reopen. It's kept. Switch ensemble and back: each keeps its own. Reset to Default, then Save.
- [ ] **Ben** Your old hand-edited order survived the update, with the new instruments merged in (Contra-alto Clarinet, Flugelhorn, Sousaphone, Bass Guitar, Synthesizer, Vocal, Choir, Part 1–5, Conductor).
- [ ] **Ben** A Conductor part is numbered 00, like the score.
- [x] **auto** The merge logic, numbering, the journal and undo are unit-tested.

## 4. Rotate Pages

- [ ] **Ben** Rotate left/right buttons stay still while you click them repeatedly. Previews are slightly bigger, and "Base rotation" sits on one line.
- [ ] **Ben** Save into a read-only folder: the message says why it failed.

## 5. Stamp

- [ ] **Ben** Stamp a password-protected PDF: you're told it failed (no silent unstamped copy). Replace leaves the original alone.
- [ ] **Ben** Images added to Stamp are sharp (as in Combine).

## 6. Across the app

- [ ] **Ben** **Open With / Dock icon** (#21), with ScoreSort quit and with it open:
  - [ ] One PDF → the tab on screen, or the "Open in…" chooser.
  - [ ] Several PDFs or a folder → Combine.
  - [ ] An image → Combine or Stamp.
  - [ ] Only ever **one** window.
  - [ ] ScoreSort did **not** become your default PDF app.
- [ ] **Ben** **Opening ScoreSort while Claude is running (#38, fixed 16 Dec):** quit and reopen Claude so it starts the new helper. Use a few ScoreSort tools in a chat (read a part list, preview a PDF), then open ScoreSort from the Dock and with Open With: it should open every time.
- [ ] **Ben** **Open/Save panels are sheets** in Split, Rotate, Stamp and Rename (they slide down from the window). Pressing Delete in the panel's file list does nothing to the tab behind.
- [ ] **Ben** **Damaged presets/stamps file:** with ScoreSort quit, copy `~/Library/Application Support/ScoreSort/ensemble-presets.json` somewhere safe, put junk in the original, then open ScoreSort. A banner says it kept a copy and loaded what it could. Put your copy back afterwards.
- [ ] **Ben** **About ScoreSort** shows the GPL licence and the Sparkle credit.
- [ ] **Ben** **Sparkle** (updated to 2.10.1): after release, check that 1.11.0 offers the update and installs it.
- [ ] **Ben** **VoiceOver (#22)** (⌘F5), a short pass:
  - [ ] Icon buttons say what they do.
  - [ ] Combine rows read their copies and preset state.
  - [ ] Split Double Pages: the cut can be adjusted and pages skipped.
  - [ ] The stamp position buttons are named.

- [ ] **Ben** **Long messages fit:** Actions ▸ Undo Last Rename… on your Silent Night folder (nothing will be renamed: the files moved) now shows a short message with the file names, and OK is on screen.
- [ ] **Ben** **Crash report (#42):** with the released build, force a crash (Activity Monitor ▸ ScoreSort ▸ ⓘ ▸ Sample is safe; to really crash it, in Terminal: `kill -SEGV $(pgrep -x ScoreSort)`), then open ScoreSort. After a second, "ScoreSort Quit Unexpectedly" offers the report; it has the version, "What happened", a short stack with "…" and a ScoreSort build ID. **Not Now** closes it, and it isn't offered again. Claude checked this with a test build (seen only in the system log: your screen was in a full-screen Space).
- [ ] **Ben** **Report a Problem (#20):** make something go wrong (for example, Actions ▸ Undo Last Rename… with nothing to undo), then Help ▸ Report a Problem…. The window lists it with no file or folder names. **Email Report…** opens a Mail draft to scoresort@benperche.com with the report filled in; send it and check it reaches your Gmail through the Porkbun forwarding. **Copy Report** copies it.

## 7. AI assistants (Claude app / command line)

- [ ] **Ben** **Shared folders only (#6):** in Claude, ask it to work on a PDF outside your shared folder. It should be refused, with a message telling you to share the folder. Tick **Also allow files and folders I give by path** and it works.
- [ ] **Ben** **Read part names:** ask Claude to split a multi-part PDF in your shared folder. It should use *read-parts*, check with previews, then split.
- [ ] **Ben** In the Claude app, the tools show as read-only or as able to change files.
- [ ] **Ben** Settings ▸ AI Assistants: Connect, Install Command and Copy Setup still work. **Don't run Connect from a Claude Code session inside the Claude app**: it quits Claude.
- Claude's own checks of the command line and the MCP server: see section 9.

## 8. Release mechanics (when you decide to release)

- [ ] **Ben** `Scripts/release.sh` (new this release): a run without `--publish` first.
- [ ] **Ben** Tidy `RELEASE_NOTES_NEXT.md`. The Split section has two overlapping "more part names" lines; merge them. The Stamp heading is empty.
- [ ] **Ben** After publishing: the Pages workflow deploys the appcast, and its byte-for-byte check passes.

---

## 9. Claude's checks (5 Dec 2026)

- [x] **Full test suite:** 763 tests in 136 suites pass on this Mac (`main` at `42bb564`). CI passed on the same commit.
- [x] **Command-line checks.** These work as they should:
  - `info` spots the double-page scan and points to `split-scans`.
  - `split-scans`, with and without `--dry-run`, finds the blank pages.
  - `preview` refuses to overwrite earlier images without `--overwrite` (fixed this release).
  - Unknown options and missing files give clear errors.
  - `--json` output is well formed.
- [x] **AI assistant (MCP) checks:**
  - A file outside your shared folder is **refused**, with a clear message about Settings ▸ AI Assistants.
  - `find` works inside `Recital/Parts`.
  - `read_parts` works there, including on a Google Drive file that was cloud-only until then.
- [x] **Part-name reading on the Ebony scans.** Speed: 0.5 s for a 3-page part, 4.5 s for the 40-page score, both including launch.

  | File | Where parts start | Names |
  |---|---|---|
  | Score | one part ✓ | "Score" ✓ |
  | Solo Clarinet, Alto 1, Bari | one part ✓ | ✓ (Alto 1 has no number) |
  | Alto 2 | one part ✓ | "Alto Saxophone 1" ✗ (should be 2) |
  | Tenor 1 | one part ✓ | not read |
  | Tenor 2 (repo copy) | one part ✓ | **"Bass"** ✗, taken from a "Bass Clarinet" doubling on page 2. Your Drive copy read "Tenor Saxophone 1": right instrument, wrong number. |
  | Hn Trumpets, cut first | 6 parts ✓ | Horn, Trumpet 1, ?, Trumpet, Trumpet 4, Trumpet 1: numbers mostly wrong |
  | Rhythm, cut first | 5 parts ✓ | ?, Piano, Guitar, ?, Bass |
  | Tbns, cut first | 3 parts ✓ | ?, Trombone 1, Trombone 2 (each one too low) |

- **Finding: Suggest Splits before Split Double Pages can merge parts.** On the uncut `Ebony Rhythm.pdf`, Guitar and Harp came back as one part. Cut first, all five parts were right. **Fixed (#40):** it now asks first, and `read-parts` says `doublePages`.
- **Finding: a later page's name can win for a single-part file** (Tenor 2 → "Bass"). **Fixed (#41):** a one-part file is named from page 1 only ("Score" excepted, after a cover), and "to …"/"take …"/"muta …" lines are never names. Rechecked on all ten Ebony PDFs: Tenor 2 uncut is now unnamed, cut it's Tenor Saxophone 1 (number misread, as before); the score is still "Score"; nothing else changed.
- **Bug found and fixed: #38. ScoreSort wouldn't open while Claude's ScoreSort helper was running.** Cause: opening any PDF made macOS register Claude's `ScoreSort mcp` helper as the running ScoreSort app, because Claude starts its helpers as standalone processes. Every open of ScoreSort then went to the windowless helper. Fixed 16 Dec: commands restart themselves without the app's identity. Checked through Claude's own launcher: before the fix the helper registered as ScoreSort; after it, it never does, and ScoreSort opened while the helper ran. `CommandIdentityTests` guards it, and fails with the fix switched off.
- [ ] **Not done by Claude:** the in-app pass (Suggest Splits, Step 2 previews), because #38 stopped the app from opening. It's in sections 1 and 6 for you.
