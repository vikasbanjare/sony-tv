# TV Remote for iPhone

A remote for a Sony BRAVIA (Google TV or Android TV) in the style of Apple's TV Remote: a big touch
surface (swipe to move, keep your finger down to keep going, tap the middle for OK, hold an edge to
repeat), seek back and forward, Play/Pause, Back, Home, Mute, Input, a volume tape you drag (or − and +
to hold), power, and Netflix, YouTube, Prime Video and JioHotstar one tap away. The bulb button at the
top opens Lights: your Wi-Fi lights, their brightness and colour, and Sync with TV.

It talks straight to the TV over your Wi-Fi with the TV's own *Simple IP control*. Nothing runs on the TV.

## 1. Turn on Simple IP control on the TV

*Settings → Network & Internet → Home network → IP control → Simple IP control* → On. Also turn on
*Remote device settings → Control remotely* and *Remote start* if your TV has them (Remote start keeps
the TV reachable in standby, so the power button can switch it on).

That's all the buttons need: Simple IP control has no key. If your TV also offers *Authentication* with a
*Pre-Shared Key* under IP control, set one and type it in the app to get your apps row and typing too.

Check it works from a Mac on the same Wi-Fi:

```sh
printf '*SEPOWR################\n' | nc -w 2 192.168.1.50 20060
```

`*SAPOWR0000000000000001` means the TV is on and listening. Nothing back means Simple IP control is off,
or the TV is in deep standby (switch it on with its own remote).

### App shortcuts

Netflix, YouTube, Prime Video and the other app tiles are opened by this repo's home screen on the TV
(it listens on port 8642 while the TV is on). Install or update it once from the Mac:

```sh
cd ~/sony-tv && git pull && sh build.sh && sh install.sh 192.168.1.50
```

Everything else works without it.

### Widgets

- **Home Screen:** press and hold the Home Screen → *Edit* → *Add Widget* → *TV Remote*. Small: play/pause
  and volume. Medium: Netflix, YouTube, Back, Home, OK, Mute, volume and play/pause.
- **Lock Screen:** press and hold the Lock Screen → *Customize* → *Lock Screen* → tap the widget area →
  *TV Remote* (volume down, play/pause, volume up; or a round play/pause).
- **Controls** (iOS 18+): Control Center or the Lock Screen's bottom corners → *Add a Control* → search
  *TV Remote* → TV Play/Pause, TV Volume Up, TV Volume Down, TV Mute, TV Power.

The widgets talk to the TV at 192.168.1.50, the address the router keeps for it.

### Lock Screen, Control Center and Siri

The app adds quick actions that work without opening it: Play/Pause, Volume Up, Volume Down, Mute,
TV Power, Skip Back, Skip Forward and Open on TV (Netflix, YouTube, Prime Video, JioHotstar).

- **Siri:** "Pause the TV with TV Remote", "Turn the TV up with TV Remote", "Open Netflix on the TV with TV Remote".
- **Action Button:** *Settings → Action Button → Shortcut* → TV Remote → pick one.

## 2. Put the app on your iPhone

You need a Mac with Xcode (free, from the App Store) and your Apple ID.

```sh
brew install xcodegen
cd iphone && xcodegen && open TVRemote.xcodeproj
```

1. In Xcode: *Settings → Accounts*, add your Apple ID.
2. Click **TVRemote** in the left column, then *Signing & Capabilities*, and pick your name under **Team**.
   If it says the bundle identifier is taken, change `com.petcat.tvremote` to something of your own.
3. Plug in the iPhone. On the iPhone: *Settings → Privacy & Security → Developer Mode* → On (it restarts).
4. Pick your iPhone at the top of Xcode and press **▶** (⌘R).
5. The first time, the iPhone asks you to trust the developer: *Settings → General → VPN & Device
   Management* → your Apple ID → *Trust*.
6. Open **TV Remote**, allow *Local Network*, check the TV's address and tap Connect.

With a free Apple ID the app works for 7 days; plug in and press ▶ again to renew it. A paid Apple
Developer account makes it last a year.
