# TV Remote for iPhone

A remote for a Sony BRAVIA (Google TV or Android TV) in the style of Apple's TV Remote: a big touch
surface (tap the middle for OK, tap an edge or swipe to move), Back, Home, Play/Pause, Mute, a volume
rocker, power, typing into the TV's search box, and your apps one tap away.

It talks straight to the TV over your Wi-Fi with the TV's own *IP control*. Nothing runs on the TV.

## 1. Turn on IP control on the TV

*Settings → Network & Internet → Home network → IP control* (on some models *Settings → Network →
Home network setup → IP control*):

- **Authentication:** *Normal and Pre-Shared Key*
- **Pre-Shared Key:** type a key of your own, like `1234`
- **Remote start:** *On*, so the app can switch the TV on from standby

Check it works from a Mac on the same Wi-Fi (put your key and your TV's address in):

```sh
curl -s -m 5 -H "X-Auth-PSK: 1234" -d '{"method":"getPowerStatus","id":1,"params":[],"version":"1.0"}' http://192.168.1.50/sony/system
```

`{"result":[{"status":"active"}],"id":1}` means it's ready. No answer means IP control is off; an
error 403 means the key is wrong.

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
6. Open **TV Remote**, allow *Local Network*, and enter the TV's address and key.

With a free Apple ID the app works for 7 days; plug in and press ▶ again to renew it. A paid Apple
Developer account makes it last a year.
