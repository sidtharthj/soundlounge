# libmpv-2.dll

What plays the user's own songs on Windows: mpv 0.42.0 with FFmpeg 9.1, built from source by this repository with
[packaging/decoder/build.sh](../../../packaging/decoder/build.sh), which names every source and its exact content. It holds only
the decoders for the songs PhonL takes, and nothing that can reach a network.

For newer versions, change the sources in that script and run the workflow *Decoder for Windows* on GitHub. Put `libmpv-2.dll`
from its result here, and its checksum below. Then run the app's own check, `app/tool/player_check.dart`.

Licence: LGPL 2.1 or later, see [assets/LGPL-mpv.txt](../../assets/LGPL-mpv.txt). The program loads the file from beside itself, so it can be replaced.

SHA-256 of the file here: `f7bf4f50e2d1fa9d2d454e454712316e78ca1df75d6a5a6afad503c37625f448`, from [this run](https://github.com/sidtharthj/PhonL/actions/runs/51969107148).
