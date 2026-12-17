# VPN Meter

[Русский](README.md) · [MIT license](LICENSE)

Compare download speeds across AmneziaVPN locations on Windows x64. VPN Meter reads your location list, switches connections through Windows UI Automation and ranks the results. This independent utility has a Russian interface.

## Try two locations first

1. Extract `VPNMeter-0.3.1-win-x64.zip` from Releases into a writable folder. The portable EXE uses Windows PowerShell 5.1, WPF and .NET Framework 4.8. It is unsigned. Node.js is optional for development.
2. Open AmneziaVPN with a subscription that lists locations. Disconnect it, disable split tunneling and leave its main window open. Run both apps with the same privileges.
3. Launch `VPNMeter.exe` and click **Обновить** (Refresh). If needed, open the All tab in AmneziaVPN with an empty search, refresh again and return to the main screen.
4. Select two locations and click **Начать** (Start). Allow up to 512 MB of payload for two locations. If prompted, disconnect any other VPN manually. **Traffic may leave your computer directly between connections.** Pause sensitive activity and leave the AmneziaVPN window alone.
5. Use **Остановить** (Stop) to cancel and wait for cleanup. The app tries to disconnect AmneziaVPN and restore the original selection. Check the connection after any interruption and restore your other VPN manually.

## Reading the results

Four HTTPS downloads from `speed.cloudflare.com` over IPv4 measure download throughput in Mbps. The first 1.5 seconds of data warm up the connection. The average excludes that period. The test stops when four consecutive half-second samples stay within 15% of their mean with all streams started, when one stream reaches 64 MB or after 10 seconds. Budget up to 256 MB per location plus overhead.

Repeat the fastest locations to check consistency. A time or volume limit means the rate may still be changing. A failed probe shows a reason below the location. The test does not verify exit geography, upload speed or access to particular websites.

## Privacy and compatibility

Cloudflare sees the connecting IP address. VPN Meter needs no subscription keys. Local `results` files can include location names, network adapters, timestamps and errors. Keep these files private. After exiting, you can remove the folder and refresh the catalog next time.

The tested setup used the Russian AmneziaVPN 5.1.1.10 client with VLESS. English client labels and other protocols need further live testing. Virtual network adapters may interfere with route detection.

## Build from source

Run `powershell.exe -NoProfile -File .\build.ps1` on Windows x64 to build and self-test `dist\VPNMeter.exe`. Run `npm test` with Node.js 24.19+ for the full offline checks. From a clean Git checkout, `powershell.exe -NoProfile -File .\release.ps1` builds a ZIP from HEAD. Check the release tag against the commit in `build.json` and verify the ZIP checksum before uploading.
