<img src="assets/icon/moon-clean-icon-128.png" width="72" alt="Moon Clean">

# Moon Clean

**Find out what takes up space on your Mac before moving files.** Inspect an app, a folder or a developer tool. Review exact paths in the native app, then decide what belongs in the Trash.

[简体中文](README.zh-CN.md) · macOS 14+ · v0.19.0 · [MIT](LICENSE)

## Build and open

Use Swift 6 and Xcode 16 or newer with a matching macOS SDK. Run these commands from the repository root.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
bash scripts/build-app.sh
open "dist/Moon Clean.app"
```

The build uses a local ad hoc signature. The app has English and Chinese controls. HTML reports currently use Chinese.

## A first scan

- **Inspect a folder.** In Reports, choose a small folder you know well. Open the HTML report and compare the largest entries with Finder. Scanning leaves the originals in place.
- **Review an application.** Drag an app from Applications onto the overview. Check its bundle, caches and logs separately. Running apps and protected data may be skipped. Some operations require administrator approval.
- **Inspect developer storage.** Review the footprint of AI and development tools. Conversations, configuration and generated work may account for space even when they are protected from cleanup.

Only the native app performs cleanup after confirmation. Moving items to Trash may leave available disk space unchanged. Local history can help restore eligible items while they remain in Trash. Keep a backup and verify the app still works before emptying Trash.

## Optional read-only CLI

```sh
skills/moon-clean-skill/scripts/moon-clean version
skills/moon-clean-skill/scripts/moon-clean folder ./Sources --redact
```

The folder command writes an HTML and JSON pair under `~/.moon-clean/reports`. For a standalone [agent skill](skills/moon-clean-skill/SKILL.md), run `bash scripts/package-skill.sh` with a fresh output directory. The default is `dist/moon-clean-skill/`.

## Privacy and limits

- Scans run locally. The optional `version --remote` command contacts GitHub. Report files can include paths, app names, sizes and timestamps. The CLI includes paths by default. Review both files even with `--redact`, especially before sending them to an agent.
- The move journal and optional app usage aggregates live under `~/Library/Application Support/MoonClean/`. Do not attach raw files to issues.
- Shared blocks, snapshots and hard links affect size estimates. Temperature readings depend on model-specific sensors and may be unavailable. Technical references include the [Stats SMC interface](https://github.com/exelban/stats/blob/master/SMC/smc.swift) and [sensor definitions](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift).

## License

[MIT](LICENSE) covers the project and its bundled reporting skill. External reference projects retain their own licenses.
