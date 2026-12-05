<p align="center">
  <img src="MacApp/Assets/AppIcon.png" width="112" alt="Apple Notes Migrator icon">
</p>

# Apple Notes Migrator

[简体中文](README.md) · **English**

Apple Notes Migrator imports notes and their attachments from other platforms into Apple Notes. It currently supports flomo. The Mac app and standalone Python scripts use AppleScript to write to Apple Notes on your Mac.

## Supported platforms

| Source | Writing, export, and migration guide | Standalone Python file |
| --- | --- | --- |
| flomo | [Flomo migration guide (Chinese)](docs/platforms/flomo.md) | [flomo_import.py](flomo_import.py) |

## Standalone Python scripts

Choose a source platform from the table and download its Python file. You can run the script from the command line or import it as a module in another Python project. The Mac app and the rest of the repository are optional. Writing to Apple Notes requires macOS.

The platform guide lists supported export formats, Python requirements, commands, and options. Preview the import before writing notes.

**Attribution required when reusing a Python file.** If you copy, adapt, or redistribute a script from this repository, credit [Apple Notes Migrator (CurtisYan)](https://github.com/CurtisYan/apple-notes-migrator) and include a link to this repository in your project documentation or source. Preserve any copyright and third-party license notices in the script.

## Mac app

The app requires macOS 14 Sonoma or later and supports both Apple silicon and Intel Macs.

1. **Choose a source and open a backup.** Pick a platform on the first launch. The app remembers your choice. For flomo, choose a ZIP, an extracted export folder, or the exported HTML file.
2. **Review the notes.** Expand a note to see its text and attachments. Edit titles in the list or rename selected notes in a batch.
3. **Choose a folder layout.** Nest tag folders under one root folder or create them directly under the selected Apple Notes account. Untagged notes can go in an uncategorized folder or directly into the root or account default folder.
4. **Import selected notes.** The first import may prompt you to let the app control Apple Notes. The app verifies attachments, marks completed notes, and deselects them automatically. Select a completed note again and confirm to create another copy.
5. **Optional: Generate titles with AI.** Configure an OpenAI-compatible Chat Completions or Anthropic Messages endpoint in Settings. The connection test sends a built-in example. Title generation sends selected note text to the configured provider. The API key is stored locally in an unencrypted file restricted to the current macOS user.

Apple Notes controls how imported HTML formatting is displayed. The app reads your export without modifying it.

To build from source, run `zsh ./build-mac-app.sh`. The resulting app is signed locally and has not been notarized by Apple.

See the [project standards (Chinese)](PROJECT_STANDARDS.md) for adding or maintaining a migration channel.
