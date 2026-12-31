# ActionGlass

GitHub Actions in the Mac menu bar, in Liquid Glass.

- **Live icon.** A ring fills as a run progresses, then turns into a green check or a red cross. A red dot marks a failure you have not seen yet.
- **One click for the list.** Runs in progress, completed and failed, with repository, workflow, branch, start time and duration.
- **Real progress.** The current job and step, and the time left, estimated from that workflow's recent successful runs.
- **Every step.** Click a run to see its jobs and steps. Open it on GitHub, cancel it or run it again.
- **Notifications** when runs fail, succeed or start.
- **Customizable.** Icon style, text and colors, glass material and size, grouping, details, repositories and how often to check.

## Install

Download the disk image from [Releases](../../releases/latest), open it and drag ActionGlass to Applications.
It needs macOS 26 or later on Apple silicon.

If macOS says it cannot check the app, open **System Settings › Privacy & Security** and choose **Open Anyway**.
That happens for releases that were not notarized by Apple.

## Sign in

ActionGlass uses your [GitHub CLI](https://cli.github.com) login, so `gh auth login` is all it needs.
You can use a personal access token instead under **Settings › Account**. It is kept in the Keychain.

## Good to know

- Checking GitHub uses no Actions minutes, and unchanged replies do not count against the hourly API limit.
- GitHub lists a job only once it can start. For a workflow without earlier successful runs, progress is counted in steps and can jump back when a new job appears.
- `actionglass://open`, `actionglass://settings` and `actionglass://refresh` work from Shortcuts and scripts.
- If a full menu bar hides the icon, open ActionGlass again from Spotlight to show the list.

## Develop

```sh
swift test                    # core tests
scripts/build.sh --install    # build, sign, install in /Applications and start
scripts/release.sh            # test, package and publish the version in VERSION
```

`Sources/ActionGlassCore` holds the GitHub client, models and progress estimate and has no UI. `Sources/ActionGlass` is the app.
