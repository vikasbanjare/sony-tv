package com.ansub.tvhome;

import android.accessibilityservice.AccessibilityService;
import android.content.Context;
import android.content.Intent;
import android.media.AudioManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.Log;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

// Makes the remote's Settings button work again. On Google TV that button belongs to Google's own
// home screen, which install.sh turns off, and the TV hands it straight to the TV's own button
// handler (which opened that home screen's settings panel), so the button did nothing. Accessibility
// services see button presses before the TV routes them, so this one takes the Settings button and
// opens the TV's Settings, wherever you are. Every other button passes straight through; it never
// looks at the screen.
//
// Sony's Bluetooth remote ("SONY TV VRC 001") doesn't send Android's Settings key for its gear
// button: it sends the Linux key KEY_FN_2 (HID usage 0x0C 0x0586), which the TV maps to its own
// code. So the button is matched by that scan code as well as by Android's Settings key.
// Every other non-arrow button is written to the log (tag PetKeys) to find any such key quickly:
//   adb logcat -s PetKeys
//
// Holding Volume: with any key-filtering accessibility service on, Android's own key repeat can stall
// part way through a long press (the volume stops moving while the button is still held). So while a
// volume button is held, this watches for the repeats; if none has come for a moment, it keeps turning
// the volume itself, about 10 steps a second, until the button is let go (and never for more than 15 s).
public final class KeyService extends AccessibilityService {
    private static final int KEY_FN_2 = 0x1df; // Linux input code of the Sony remote's gear button
    private static final long STALL_MS = 260, STEP_MS = 100, MAX_HOLD_MS = 15000;

    private final Handler main = new Handler(Looper.getMainLooper());
    private int heldVolume;          // KEYCODE_VOLUME_UP / _DOWN while held, else 0
    private long heldSince, lastSeen;
    private final Runnable keepGoing = new Runnable() {
        @Override public void run() {
            if (heldVolume == 0) return;
            long now = SystemClock.uptimeMillis();
            if (now - heldSince > MAX_HOLD_MS) { heldVolume = 0; return; }
            if (now - lastSeen >= STALL_MS) {
                AudioManager audio = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
                if (audio != null) {
                    audio.adjustSuggestedStreamVolume(heldVolume == KeyEvent.KEYCODE_VOLUME_UP
                            ? AudioManager.ADJUST_RAISE : AudioManager.ADJUST_LOWER,
                            AudioManager.USE_DEFAULT_STREAM_TYPE, AudioManager.FLAG_SHOW_UI);
                }
            }
            main.postDelayed(this, STEP_MS);
        }
    };

    private void volume(KeyEvent e) {
        int code = e.getKeyCode();
        if (code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN) return;
        long now = SystemClock.uptimeMillis();
        if (e.getAction() == KeyEvent.ACTION_DOWN) {
            if (e.getRepeatCount() == 0 || heldVolume != code) {
                heldVolume = code;
                heldSince = now;
                main.removeCallbacks(keepGoing);
                main.postDelayed(keepGoing, 450); // the TV's own repeat normally starts by then
            }
            lastSeen = now;
        } else if (e.getAction() == KeyEvent.ACTION_UP && heldVolume == code) {
            heldVolume = 0;
            main.removeCallbacks(keepGoing);
        }
    }

    @Override
    protected boolean onKeyEvent(KeyEvent e) {
        int code = e.getKeyCode(), scan = e.getScanCode();
        boolean settings = code == KeyEvent.KEYCODE_SETTINGS || scan == KEY_FN_2;
        volume(e);
        if (e.getAction() == KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0 && !arrow(code))
            Log.i("PetKeys", KeyEvent.keyCodeToString(code) + " scan " + scan + (settings ? " -> Settings" : ""));
        if (!settings) return false;
        if (e.getAction() == KeyEvent.ACTION_UP) {
            try {
                Intent i = MainActivity.direct(this, new Intent(Settings.ACTION_SETTINGS));
                startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            } catch (Exception ex) {
                Log.w("PetKeys", "couldn't open Settings: " + ex);
            }
        }
        return true;
    }

    private static boolean arrow(int code) {
        return code == KeyEvent.KEYCODE_DPAD_UP || code == KeyEvent.KEYCODE_DPAD_DOWN
                || code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT
                || code == KeyEvent.KEYCODE_DPAD_CENTER;
    }

    @Override protected void onServiceConnected() { Log.i("PetKeys", "listening for the Settings button"); }
    @Override public void onAccessibilityEvent(AccessibilityEvent event) {}
    @Override public void onInterrupt() {}
}
