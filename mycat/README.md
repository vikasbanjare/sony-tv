# Your cat

Put a photo of your cat here as `cat.jpg` (frame her in the middle, on a plain background if you can), then:

```sh
pip3 install pillow
python3 tools/catify.py mycat/cat.jpg --coat tabby --eyes green --name Mishti
```

- `--coat` is what she is: `tabby` (stripes), `solid` (one colour: black, grey, ginger, white), or `tuxedo` (dark with a white chest and paws).
- `--eyes` is `green`, `gold`, `blue`, `copper`, `hazel`, or any hex colour.
- `--name` goes in the greeting on the home screen.

It writes `mycat/cat.json` with her colours and prints them. If one looks wrong, edit the file (any hex colour works).

Then run `sh install.sh <TV_IP>` or `sh cat.sh <TV_IP>` again: both read `cat.json` and send her colours to the TV.

`cat.jpg` and `cat.json` are yours; git ignores them, so they stay out of the repo when you share it.

## Your own wallpaper (optional)

Drop an image at `mycat/wallpaper.jpg` and it becomes the home-screen wallpaper (any JPG; a 16:9
photo looks best). `install.sh` pushes it to the TV. Without one, the home screen uses the
built-in Apple-style gradients, which drift and change mood every few minutes. Like `cat.jpg`,
`wallpaper.jpg` is git-ignored, so it stays out of the repo when you share it.
