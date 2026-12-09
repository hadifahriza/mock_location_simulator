# Screenshots

The README references `simulation.gif`. To record it:

```powershell
adb shell screenrecord /sdcard/sim.mp4      # stop with Ctrl+C after ~15 s
adb pull /sdcard/sim.mp4
ffmpeg -i sim.mp4 -vf "fps=12,scale=360:-1" -loop 0 simulation.gif
```

Suggested screenshots: `home.png` (map with a route), `route_builder.png`, `vehicle_sheet.png`, `simulation.png`, `setup_guide.png`.
