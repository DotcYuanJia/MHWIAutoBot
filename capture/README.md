# Record one offline hunt

[Back to setup](../README.md)

Recording is optional. The recorder captures the Wilds window and its process audio without opening a microphone. It waits for video and audio before starting the controller.

Use Windows, an NVIDIA GPU with H.264 NVENC, FFmpeg and FFprobe on `PATH`, and Visual Studio 2022 Community with the C++ tools and Windows SDK. Adjust the Visual Studio path in [build.cmd](build.cmd) for other editions. Run the following in PowerShell at the repository root.

```powershell
.\capture\build.cmd
python -m pip install windows-capture==2.0.1 opencv-python-headless==4.11.0.86
ffmpeg -hide_banner -encoders | Select-String 'h264_nvenc'
```

Start the game and load an offline camp. Test the capture without sending input.

```powershell
$game = Get-Process -Name MonsterHunterWilds
python -B -X utf8 capture/hunt.py $game.Id $game.MainWindowHandle --probe --fps 30
```

For a hunt, allow 40 GiB of free space. Paste both lines together and switch back to the game during the five-second countdown.

```powershell
Start-Sleep -Seconds 5
python -B -X utf8 capture/hunt.py $game.Id $game.MainWindowHandle --quest 650002 --fps 30
```

Use `600100` for A Silent Flash. **F8 stops controller input.** Let the recorder finish writing the MP4 under `runs/`. After verifying the streams, it moves the raw video and audio to `trash/` unless you pass `--keep-raw`. Check the game UI for personal information before sharing footage.
