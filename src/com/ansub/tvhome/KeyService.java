package com.ansub.tvhome;

import android.accessibilityservice.AccessibilityService;
import android.content.Intent;
import android.provider.Settings;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

// Makes the remote's Settings button work again. On Google TV that button belongs to Google's own
// home screen, which install.sh turns off, and the TV hands it straight to that (switched-off) app,
// so the button did nothing, even on this home screen. Accessibility services see button presses
// before the TV routes them, so this one takes the Settings button and opens the TV's Settings,
// wherever you are. Every other button passes straight through; it never looks at the screen.
public final class KeyService extends AccessibilityService {
    @Override
    protected boolean onKeyEvent(KeyEvent e) {
        if (e.getKeyCode() != KeyEvent.KEYCODE_SETTINGS) return false;
        if (e.getAction() == KeyEvent.ACTION_UP) {
            try {
                Intent i = MainActivity.direct(this, new Intent(Settings.ACTION_SETTINGS));
                startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            } catch (Exception ignored) {}
        }
        return true;
    }

    @Override public void onAccessibilityEvent(AccessibilityEvent event) {}
    @Override public void onInterrupt() {}
}
