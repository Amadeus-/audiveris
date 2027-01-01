# WARNING
### Beware of sites `audiveris.com` and `audiveris.net`!

```diff
- The sites https://audiveris.com https://audiveris.net  (note the `.com` and `.net` extensions)
-  have nothing to do with Audiveris.
- They are reported to be high-risk websites, flagged by online security scanners as potential scams.
```
| audiveris.com | audiveris.net |
| :---:         | :---:         |
|![](https://github.com/Audiveris/audiveris.github.io/blob/master/assets/images/audiveris.com.png)|![](https://github.com/Audiveris/audiveris.github.io/blob/master/assets/images/audiveris.net.png)|

```diff
- These twin sites are aesthetically pleasing and look like advertisement for the Audiveris software.
- However, users report that links redirect to pages dedicated to cryptocurrencies, sports betting, etc.
- They have all the hallmarks of phishing sites…
- Worse, their download buttons and "install" commands run hidden scripts
-  that can install malware and steal data.
```

**Never download a file or copy a command from these sites.**  
Audiveris is distributed only from this GitHub repository (see [Stable releases](#stable-releases) below)
and through the `winget`, `scoop` and Flathub packages built from it.  
If you have already run a command or an installer taken from one of these sites,
consider your computer compromised: run a malware scanner and change the passwords used on it.  
User reports are gathered in issues [#934](https://github.com/Audiveris/audiveris/issues/934)
and [#955](https://github.com/Audiveris/audiveris/issues/955).

![](https://github.com/Audiveris/docs/blob/master/images/SplashLogo.png)
Logo crafted by [Katka](https://www.facebook.com/katkastreetart/)

# Reprise fork changes (over upstream)

This is a fork of [Audiveris](https://github.com/Audiveris/audiveris), used as the OMR engine
behind **Reprise**. The `reprise` branch carries the OMR-engine improvements listed below, which
are **not** present in upstream `development` or in any upstream release. The `development` branch
here is kept as a pristine mirror of upstream.

This is a living list, updated as fork engine patches are added. Fork infrastructure (the
`+Build+`/`+Update+` setup scripts, the developer Guide, and `.gitattributes`) is intentionally
not listed here — only engine behavior changes are.

| Change | What it does, and why | Commit |
| --- | --- | --- |
| Octave-shift (8va/8vb) staff + span | Binds an octave shift to the correct staff of a grand staff (the staff it sits above/below, rather than just the ordinate-closest one) and measures the real extent of the dashed "8va&nbsp;-&nbsp;-&nbsp;-&nbsp;-" line from the image. The exported MusicXML `<octave-shift>` is then a complete start+stop spanner on the right staff. Previously the sign could attach to the wrong staff and emit an orphan start with no matching stop, which downstream importers silently discard. | `5039ecf9b` |
| Organ grand-staff brace switch | Adds a `bracedToConnectedPartBelow` processing switch so a detected manual brace that is bar-connected to the part below fuses into a single grand staff, instead of being rejected and over-split into separate parts. | `e05500bdb` |
| Drop positioned `<credit>` on export | Omits absolutely-positioned `<credit>` elements from the exported MusicXML, so stray page-positioned credit text does not leak into the importing application as misplaced frames. | `27696f3cf` |
| Footer text role + export | Adds a new `Footer` text role for long bottom-margin text (publisher / license / edition notices that previously mis-classified as scattered lyrics). The role is pure geometry (`TextRole.guess`: last system, far below the staff, low on the page), runs after the short-centered copyright (`Rights`) test so true copyright lines are unaffected, and exports one bottom-positioned `<credit credit-type="footer">` per row (the one positioned credit the export keeps after the drop above). The Reprise import routes on `credit-type="footer"` to place the text below the copyright, aligned per the scan. Left/center/right `halign` is derived edge-first — a line whose left edge sits at the left margin is LEFT even when its centroid is page-central because the text wraps wide (the earlier centroid-only test mis-called such long lines `center`); CENTER is kept only for lines indented from both margins and roughly page-centered; tunable via `footerEdgeDx`. | `55fdc3bb7`, `f28814382` |
| Image-bounds crash guard | Clamps `AreaUtil.verticalCore` pixel accesses to the image bounds, guarding against an out-of-bounds crash on certain inputs. | `12aa8552c` |

# Audiveris - Open-source Optical Music Recognition

The goal of an OMR application is to allow the end-user to transcribe a score image into
its symbolic counterpart.
This opens the door to its further use by many kinds of digital processing such as
playback, music edition, searching, republishing, etc.

The Audiveris application is built around the tight integration of two main components:
an OMR engine and an OMR editor.
- The OMR engine combines many techniques, depending on the type of entities to be recognized
-- *ad-hoc* methods for lines, image morphological closing for beams, external OCR for texts,
template matching for heads, neural network for all other fixed-size shapes.   
Significant progresses have been made, especially regarding poor-quality scores,
but experience tells us that a 100% recognition ratio is simply out of reach in many cases.
- The OMR editor thus comes into play to overcome engine weaknesses in convenient ways.
The user can preselect processing switches to adapt the OMR engine before launching the
transcription of the current score.
Then the remaining mistakes can generally be quickly fixed
via the manual editing of a few music symbols.

## Key characteristics

* Good recognition efficiency on real-world quality scores (as those seen on the [IMSLP][imslp] site)
* Effective support for large scores (with up to hundreds of pages)
* Convenient user-oriented interface to detect and correct most OMR errors
* Available on Windows, Linux and macOS
* Open source

The core of engine music information (OMR data) is fully documented and made publicly available,
either directly via XML-based `.omr` project files or via the Java API of this software.   
Audiveris comes with an integrated exporter to write (a subset of) this OMR data into
[MusicXML][musicxml] 4.0 format.
In the future, other exporters are expected to build upon OMR data to support other target formats.

## Stable releases

On a rather regular basis, typically every 6 to 12 months, a new release is made available
on the dedicated [Audiveris Releases][releases] page.

The goal of a release is to provide significant improvements, well tested and integrated,
resulting in a software as easy as possible to install and use.

Since the release 5.5, an installer is provided for each of the main OSes
(**Windows**, **Linux** and **macOS**) and comes with a pre-installed Java Runtime Environment (JRE).
You can download any installer file from the **Assets** section, at the end of the chosen release:

| OS name | Installer file extension |
| :---    | :---   |
| Windows | `.msi` |
| Linux   | `.deb` |
| macOS   | `.dmg` |

Additional installation means:
- Under **Windows**, the _`winget`_ or _`scoop`_ utilities can be directly used to install the application.
- Under **Linux**, a _`flatpak`_ package, also with a suitable JRE included,
can be installed from the [Flathub] site.

See installers details in the handbook [installation] section.

## Development versions

The Audiveris project is developed on GitHub, the site you are reading.  
Any one can clone, build and run this software. 
The needed tools are `git`, `gradle` and a Java Development Kit (`jdk`),
as described in the handbook [sources][sources] section.

There are two main branches in the Audiveris project:
- the `master` branch is the GitHub default branch;
we use it for releases, and only for them.
- the `development` branch is the one where all developments continuously take place;
Periodically, when a release is to be made, we merge the development branch into the master branch.

See details in the [Wiki article][workflow] dedicated to the chosen development workflow.

## Further Information

- For users: the Audiveris [User Handbook][handbook].
- For developers: the [Project Structure][project] and the [Wiki][audiveris-wiki] set of articles.

[audiveris-wiki]: https://github.com/Audiveris/audiveris/wiki
[Flathub]:        https://flathub.org/apps/org.audiveris.audiveris
[handbook]:       https://audiveris.github.io/audiveris/
[imslp]:          https://imslp.org/
[installation]:   https://audiveris.github.io/audiveris/_pages/tutorials/install/binaries/
[musicxml]:       http://www.musicxml.com/
[project]:        project-structure.md
[releases]:       https://github.com/Audiveris/audiveris/releases
[sources]:        https://audiveris.github.io/audiveris/_pages/tutorials/install/sources/
[workflow]:       https://github.com/Audiveris/audiveris/wiki/Git-Workflow
