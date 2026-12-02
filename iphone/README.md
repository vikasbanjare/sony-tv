# TV Remote for iPhone

A remote for a Sony BRAVIA (Google TV or Android TV) in the style of Apple's TV Remote: a big touch
surface (tap the middle for OK, tap an edge or swipe to move), Back, Home, Play/Pause, Mute, a volume
rocker, power, typing into the TV's search box, and your apps one tap away.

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
