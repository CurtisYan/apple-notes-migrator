<p align="center">
  <img src="MacApp/Assets/AppIcon.png" width="112" alt="Apple Notes Migrator icon">
</p>

# Apple Notes Migrator

[简体中文](README.md) · **English**

Migrate and organize notes in Apple Notes on your Mac. The app currently imports notes and attachments from flomo.

## Supported platforms

| Source | Writing, export, and migration guide | Standalone Python file |
| --- | --- | --- |
| flomo | [Flomo migration guide (Chinese)](docs/platforms/flomo.md) | [flomo_import.py](flomo_import.py) |

## Standalone Python scripts

Choose a source platform from the table and download its Python file. You can run the script from the command line or import it as a module in another Python project. The Mac app and the rest of the repository are optional. Writing to Apple Notes requires macOS.

The platform guide lists supported export formats, Python requirements, commands, and options.

**Attribution required when reusing a Python file.** If you copy, adapt, or redistribute a script from this repository, credit [Apple Notes Migrator (CurtisYan)](https://github.com/CurtisYan/apple-notes-migrator) and include a link to this repository in your project documentation or source. Preserve any copyright and third-party license notices in the script.

## Mac app

[Download the Mac app](https://github.com/CurtisYan/apple-notes-migrator/releases/latest). Supports macOS 14 Sonoma and later on Apple silicon and Intel Macs.

- Import notes and attachments from flomo ZIP files, folders, or HTML exports.
- Preview note content and attachments, and rename notes individually or in bulk.
- Filter notes by tag and organize them into folders based on tag hierarchy.
- Import in batches, track completed notes, and create copies after confirmation.
- **Apple Notes file operations.** Browse folders, open notes, and move notes and subfolders in bulk within an account. Moves support drag and drop, undo, and redo.
- Optionally generate titles with OpenAI-compatible or Anthropic Messages endpoints. Generate titles in batches and compare recommendations or all suggestions in a separate window. Apply titles individually or in bulk.

## Data privacy

Apple Notes management data is read and processed locally on your Mac. Optional AI title generation sends the selected import titles and excerpts to the AI service you configure.

## Building from source

Run `zsh ./build-mac-app.sh` to build the Mac app.

See the [project standards (Chinese)](PROJECT_STANDARDS.md) for adding or maintaining a migration channel.
