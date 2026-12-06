# Tatakikun for Windows

Build the language packs on macOS with `scripts/build-packs.sh zh,ja,en`. Copy
the resulting `build/packs` directory to the Windows checkout. Open the native
x64 or ARM64 Visual Studio 2022 Developer PowerShell with the Windows 11 SDK
and Swift 6.3.3 available, then run `windows/build.ps1`. The resulting
`dist/tatakikun-ime` directory is the installable package for that architecture.

## Install and type

1. Extract the entire package. From a native, administrator PowerShell run
   `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`.
2. Press **Win+Space** and select **Tatakikun** under English (United States).
   If the profile is absent, add English (United States) in **Settings → Time &
   language → Language & region**, then add Tatakikun in its language options.
   Sign out and back in if Windows still shows the old input list.
3. Try `woaini`, `watashi`, and `hello` in Notepad or an editable browser
   field. The panel shows candidates from the same Swift engine and English,
   Chinese and Japanese packs. Try `bj` for initials or `compu` for a partial
   English match.
4. Press **Space** to accept, press the candidate number, or click the
   candidate. Use **← / →** to move and **↓ / Tab** to see more candidates.
   **Enter** inserts the letters as typed and **Esc** closes the expanded panel
   or cancels composition. The keyboard learns choices in
   `%LOCALAPPDATA%\Tatakikun\history.tsv` for the current Windows user.

The x64 and ARM64 packages are for matching native Windows apps. Sign out or
restart running apps after replacing an installed build. To unregister the
input method, switch to another keyboard, then run the install command with
`-Unregister`. Windows retains your learned choices and the installer leaves
the package files in Program Files.
