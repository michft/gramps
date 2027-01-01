# Kinledger for macOS 27 and iPadOS 27

This standalone SwiftUI viewer opens family trees locally on Mac and iPad. Use **Open Tree** to read one of these formats.

| File | Supported input |
| --- | --- |
| GEDCOM (`.ged`, `.gedcom`) | UTF-8, ASCII, ANSEL, Windows-1252 (ANSI) and UTF-16. Legacy encodings should have a matching CHAR declaration. |
| MyHeritage ZEDCOM (`.zed`, `.uzed`) | Open the original file directly. Kinledger reads a single unencrypted tree of up to 128 MiB in memory, including English name and place fields. It ignores companion XML. |
| Personal Ancestral File (`.paf`) | PAF 5 and the recovered PAF 3 300/300 layout. Reads names, family links and supported vital dates and places. Unknown date qualifiers can leave dates blank. |
| Gramps XML (`.gramps`) | Plain UTF-8 XML or a single gzip member expanding to at most 128 MiB. Reads the tree without restoring a database or opening linked media. |

Opening a file leaves it unchanged. Keep originals for desktop editing and backup. The viewer does not load live databases, packages, general ZIP archives or GTK plugins. Damaged and unsupported PAF layouts require a recovered GEDCOM export. No Python installation is needed.

## Xcode

Open [Kinledger.xcworkspace](../../Kinledger.xcworkspace) at the checkout root and choose the Mac or iPad scheme. Both build the Swift files in this directory. Debug uses `net.mich431.kinledger.dev` and Release uses `net.mich431.kinledger`. Xcode bundles a fictional 15-person sample.

## Command-line builds

Both build scripts accept `dev` (default) or `prod`. Select the identifier explicitly when building from a release branch.

| Build | Bundle ID | Output directory |
| --- | --- | --- |
| `dev` | `net.mich431.kinledger.dev` | `build/native/` |
| `prod` | `net.mich431.kinledger` | `build/native/prod/` |

Use `mac/Kinledger/build.sh prod` for Mac or `mac/Kinledger/build-ipad.sh prod` for iPad. Both variants use local ad hoc signing. TestFlight distribution requires a separate signed archive and upload.

On macOS 27 with full Xcode 27 installed, run from the repository root.

```sh
mac/Kinledger/build.sh
open "build/native/Kinledger.app" example/gedcom/sample.ged
```

The script uses Xcode in /Applications by default. Set DEVELOPER_DIR for another installation. It runs the parser tests and offscreen Metal pixel checks when a GPU is available, builds for the host architecture and verifies the ad hoc signature. The bundle is for local use.

## iPadOS 27

Local documents are available in Files → On My iPad → Kinledger. Use Open Tree to select files, including trees stored under Gramps Native from the previous installation. Keep a separate backup before removing the app, which also removes its local documents.

Run `mac/Kinledger/build-ipad.sh` with Xcode 27. It builds two iPad-only bundles in the selected output directory. The `iphonesimulator` bundle runs in an iPadOS 27 simulator. The `iphoneos` bundle targets physical ARM64 iPads and requires development signing and provisioning before installation. Both use a local ad hoc signature.

Choose Explore Sample Tree to try the bundled example, or Open Tree to select a supported tree in Files. The iPad app reads the selection for this session. Reopen the document after quitting. Close Tree clears the current selection without deleting the file. In Charts, pinch to zoom, drag to pan and tap Fit to reset. Use the tree menu at the bottom of the sidebar to open another file or close the current tree.

Under **Library** in the left sidebar, tap **People**, **Families** or **Events** to close the current person and open that list. This also works when the inspector covers the list you tap. Each list keeps its own search and expanded rows until you change trees. Clear the search field to see all records. Tap a family or event to reveal its members or participants.

Tap a name to open Relationships. Tap **Done** to close the person and return to the list or chart you came from. From Relationships or Charts, tap **‹ People** or press Command-1 to go straight to People, even with the sidebar hidden. Use the clock menu to move back and forward through people you've visited. The inspector opens on request and has its own **Done** button.

In **Charts**, tap the blue person with the chevron to open Relationships. Tap another person to refocus the chart, then tap their blue card or circle to open their profile. In the text outline, tap the first name to open the active person. **Done** returns to the same chart layout. It keeps your zoom and position unless you changed the active person.

### Check navigation with the sample tree

1. Hide the sidebar, search for **Alder**, open **Cora Alder**, then follow **Alma Reed**. Tap **‹ People**. All seven Alder results should be visible without the inspector.
2. Clear the search and check that all 15 people return. Choose **By surname**, expand **Alder**, open **Cora Alder** and tap **Chart**. Tap **‹ People** and confirm **Alder** is still expanded.
3. Show the sidebar and open **Cora Alder**. Tap **Families** once. Check that five families appear, search for **Reed**, expand **F3** and open **Alma Reed**.
4. Tap **Events** once, search for **1878**, expand the birth and open **Cora Alder**. Tap **People** under **Library** and confirm the people list returns on the first tap.
5. Return to **Families**. Check that **Reed** is still in the search field and **F3** is expanded. Open **Alma Reed**, tap **Done** and confirm you return to the same family.
6. In each Library list, open **Inspector**, then tap that same list in the sidebar. Check the inspector closes on the first tap.
7. Open **Iris Vale** in **Pedigree**. Tap **Felix Vale** to refocus, then tap his blue card. Check that Relationships opens for Felix. Tap **Done**, choose **Descendant fan**, zoom in and tap the blue centre. **Done** should restore the zoomed fan. Repeat with **Text outline** enabled.

## Explore a tree on Mac

On Mac, open a file with Command-O. The app remembers its path and reopens it on launch. File → Close Tree clears that path. Work on copies of archival files. Names and dates are visible without redaction.

- Command-1 opens People. Search by name, ID or date. Switch between surname groups and a sortable table. Date sorting uses source text, including uncertain dates.
- Select a row to inspect it. Use Focus to change the active person or double-click to open Relationships. Command-[ and Command-] navigate person history.
- Command-2 shows family groups and personal events. Select a relative to follow that branch.
- Command-3 opens Charts. Choose Pedigree, Ancestor fan, Descendant fan or Two-way fan. Use the Chart layout toolbar popover for direction, style, fan shape, record IDs or the text outline. Click a relative to refocus or click the active person to open Relationships.
- Command-4 and Command-5 open Families and Events. Expand a row to visit a participant.

The reader uses primary names, family links and selected event types. It omits media, citations, notes and unsupported fields. Its charts combine parent links across families without distinguishing biological and adoptive relationships. Check the family groups before interpreting a chart.


## Chart rendering

MetalKit draws pedigree cards, connectors and fan sectors on demand. SwiftUI handles labels, navigation and the accessibility representation. Drag to pan, use the trackpad or pinch to zoom, and select a person to refocus. Fit resets the viewport. The renderer compiles its shader on the device through Metal, so no offline Metal toolchain is required. If Metal is unavailable the chart switches to its text outline.
