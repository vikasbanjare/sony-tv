package com.ansub.tvhome;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.view.View;
import android.view.WindowManager;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

// Lets the iPhone remote (iphone/) open apps on the TV. The TV's own Simple IP control only sends
// remote buttons, so the home screen listens on the home network for one-line requests:
//   apps            → "package<TAB>name" for each app on the TV, then a line with "."
//   open <package>  → opens that app; answers "ok" or "no"
//   icon <package>  → the app's own TV banner (its logo) as one line of base64 PNG, or "-"
//   appicon <package> → the app's square icon, full bleed (no mask), 192×192, base64 PNG, or "-"
//   ping            → "pong"
//   sleep <minutes> → turns the TV off (standby) after that many minutes; "sleep 0" cancels. Answers "ok".
//   sleep?          → minutes left on the sleep timer, or "0"
//   flash           → answers "ok" (or "no"), then fills the screen for about 2.3 s with black, white,
//                     black, white, red, green, blue (330 ms each) over whatever is playing, so the
//                     iPhone's camera can see exactly where the screen is and how it shows each colour.
// It only opens apps that are on the TV, and only the way their own icon would.
public final class RemoteService extends Service {
    static final int PORT = 8642;
    private static final String CHANNEL = "remote";

    private volatile boolean running;
    private ServerSocket server;

    // Started by the home screen when it opens, so it's there whenever the TV is on.
    static void start(Context c) {
        try {
            Intent i = new Intent(c, RemoteService.class);
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i);
            else c.startService(i);
        } catch (Exception ignored) {}
    }

    @Override
    public void onCreate() {
        super.onCreate();
        // A foreground service, so Android keeps it while another app plays. TVs don't show the notice.
        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm != null) nm.createNotificationChannel(
                    new NotificationChannel(CHANNEL, "iPhone remote", NotificationManager.IMPORTANCE_MIN));
            b = new Notification.Builder(this, CHANNEL);
        } else {
            b = new Notification.Builder(this);
        }
        Notification n = b.setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle("iPhone remote").setOngoing(true).build();
        try { startForeground(1, n); } catch (Exception ignored) {}
        running = true;
        Thread t = new Thread(this::serve, "remote");
        t.setDaemon(true);
        t.start();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        running = false;
        try { if (server != null) server.close(); } catch (Exception ignored) {}
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }

    private void serve() {
        while (running) {
            try (ServerSocket s = new ServerSocket()) {
                s.setReuseAddress(true);
                s.bind(new InetSocketAddress(PORT));
                server = s;
                while (running) {
                    final Socket client = s.accept();
                    Thread t = new Thread(() -> handle(client), "remote-client");
                    t.setDaemon(true);
                    t.start();
                }
            } catch (Exception e) {
                if (!running) return;
                try { Thread.sleep(3000); } catch (InterruptedException ie) { return; }
            }
        }
    }

    private void handle(Socket client) {
        try (Socket c = client) {
            c.setSoTimeout(60000);
            BufferedReader in = new BufferedReader(new InputStreamReader(c.getInputStream(), StandardCharsets.UTF_8));
            OutputStream out = c.getOutputStream();
            String line;
            while ((line = in.readLine()) != null) {
                line = line.trim();
                String reply;
                if (line.equals("ping")) {
                    reply = "pong\n";
                } else if (line.equals("apps")) {
                    StringBuilder sb = new StringBuilder();
                    for (Map.Entry<String, String> e : apps().entrySet())
                        sb.append(e.getKey()).append('\t').append(e.getValue().replace('\t', ' ').replace('\n', ' ')).append('\n');
                    reply = sb.append(".\n").toString();
                } else if (line.startsWith("appicon ")) {
                    String png = appIcon(line.substring(8).trim());
                    reply = (png == null ? "-" : png) + "\n";
                } else if (line.startsWith("icon ")) {
                    String png = icon(line.substring(5).trim());
                    reply = (png == null ? "-" : png) + "\n";
                } else if (line.equals("flash")) {
                    reply = flash() ? "ok\n" : "no\n";
                } else if (line.equals("sleep?")) {
                    long left = sleepAt == 0 ? 0 : Math.max(0, (sleepAt - System.currentTimeMillis() + 59999) / 60000);
                    reply = left + "\n";
                } else if (line.startsWith("sleep ")) {
                    int minutes;
                    try { minutes = Integer.parseInt(line.substring(6).trim()); } catch (NumberFormatException e) { minutes = -1; }
                    reply = minutes >= 0 && minutes <= 600 && sleepIn(minutes) ? "ok\n" : "no\n";
                } else if (line.startsWith("open ")) {
                    reply = open(line.substring(5).trim()) ? "ok\n" : "no\n";
                } else {
                    reply = "?\n";
                }
                out.write(reply.getBytes(StandardCharsets.UTF_8));
                out.flush();
            }
        } catch (Exception ignored) {}
    }

    // MARK: Sleep timer. Runs here on the TV, so it works with the iPhone locked or away. At the end it asks the
    // TV's own Simple IP control (port 20060, on this TV) for standby.
    private final Handler sleepHandler = new Handler(Looper.getMainLooper());
    private volatile long sleepAt;
    private final Runnable sleepNow = () -> {
        sleepAt = 0;
        new Thread(() -> {
            for (String host : new String[] { "127.0.0.1", "localhost" }) {
                try (Socket s = new Socket()) {
                    s.connect(new InetSocketAddress(host, 20060), 2000);
                    s.getOutputStream().write("*SCPOWR0000000000000000\n".getBytes(StandardCharsets.US_ASCII));
                    s.getOutputStream().flush();
                    Thread.sleep(300);
                    return;
                } catch (Exception ignored) {}
            }
        }).start();
    };

    private boolean sleepIn(int minutes) {
        sleepHandler.removeCallbacks(sleepNow);
        if (minutes == 0) { sleepAt = 0; return true; }
        sleepAt = System.currentTimeMillis() + minutes * 60000L;
        return sleepHandler.postDelayed(sleepNow, minutes * 60000L);
    }

    private static final int[] FLASH = { Color.BLACK, Color.WHITE, Color.BLACK, Color.WHITE, Color.RED, Color.GREEN, Color.BLUE };
    private static final int STEP_MS = 330;
    private volatile boolean flashing;

    // Shows the calibration colours in a full-screen overlay (install.sh allows overlays), then removes it.
    private boolean flash() {
        if (flashing) return true;
        flashing = true;
        final boolean[] shown = { false };
        final CountDownLatch added = new CountDownLatch(1);
        final Handler main = new Handler(Looper.getMainLooper());
        main.post(() -> {
            final WindowManager wm = (WindowManager) getSystemService(WINDOW_SERVICE);
            final View v = new View(this);
            v.setBackgroundColor(FLASH[0]);
            int type = Build.VERSION.SDK_INT >= 26 ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY : WindowManager.LayoutParams.TYPE_PHONE;
            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT, type,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                            | WindowManager.LayoutParams.FLAG_FULLSCREEN,
                    PixelFormat.OPAQUE);
            try {
                wm.addView(v, lp);
                shown[0] = true;
            } catch (Exception e) {
                flashing = false;
                added.countDown();
                return;
            }
            added.countDown();
            for (int i = 1; i <= FLASH.length; i++) {
                final int step = i;
                main.postDelayed(() -> {
                    if (step < FLASH.length) { v.setBackgroundColor(FLASH[step]); return; }
                    try { wm.removeView(v); } catch (Exception ignored) {}
                    flashing = false;
                }, (long) STEP_MS * i);
            }
        });
        try { added.await(2, TimeUnit.SECONDS); } catch (InterruptedException ignored) {}
        return shown[0];
    }

    // Every app with a TV (or normal) launcher icon: package → name.
    private Map<String, String> apps() {
        PackageManager pm = getPackageManager();
        Map<String, String> out = new LinkedHashMap<>();
        for (String category : new String[] {Intent.CATEGORY_LEANBACK_LAUNCHER, Intent.CATEGORY_LAUNCHER}) {
            List<ResolveInfo> list = pm.queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(category), 0);
            for (ResolveInfo ri : list) {
                String p = ri.activityInfo.packageName;
                if (out.containsKey(p) || p.equals(getPackageName())) continue;
                CharSequence label = ri.loadLabel(pm);
                out.put(p, label == null ? p : label.toString());
            }
        }
        return out;
    }

    // The app's TV banner (the logo it shows on the TV's own home screen), else its icon, as a PNG at
    // most 320 pixels wide, in base64.
    private String icon(String pkg) {
        if (pkg.isEmpty() || pkg.contains(" ")) return null;
        PackageManager pm = getPackageManager();
        android.graphics.drawable.Drawable d = null;
        try {
            Intent li = pm.getLeanbackLaunchIntentForPackage(pkg);
            if (li != null) d = pm.getActivityBanner(li);
            if (d == null) d = pm.getApplicationBanner(pkg);
            if (d == null) d = pm.getApplicationIcon(pkg);
        } catch (Exception e) {
            return null;
        }
        if (d == null) return null;
        int w = d.getIntrinsicWidth() > 0 ? d.getIntrinsicWidth() : 320;
        int h = d.getIntrinsicHeight() > 0 ? d.getIntrinsicHeight() : 180;
        float scale = Math.min(1f, 320f / w);
        int bw = Math.max(1, Math.round(w * scale)), bh = Math.max(1, Math.round(h * scale));
        try {
            android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(bw, bh, android.graphics.Bitmap.Config.ARGB_8888);
            d.setBounds(0, 0, bw, bh);
            d.draw(new android.graphics.Canvas(b));
            java.io.ByteArrayOutputStream png = new java.io.ByteArrayOutputStream();
            b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, png);
            b.recycle();
            return android.util.Base64.encodeToString(png.toByteArray(), android.util.Base64.NO_WRAP);
        } catch (Throwable t) {
            return null;
        }
    }

    // The app's launcher icon as a full square, for the phone to round itself like an iPhone icon.
    // Adaptive icons are drawn from their two layers without the TV's mask, scaled so the part a
    // launcher would show fills the square.
    private String appIcon(String pkg) {
        if (pkg.isEmpty() || pkg.contains(" ")) return null;
        final int n = 192;
        try {
            android.graphics.drawable.Drawable d = getPackageManager().getApplicationIcon(pkg);
            android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(n, n, android.graphics.Bitmap.Config.ARGB_8888);
            android.graphics.Canvas c = new android.graphics.Canvas(b);
            if (Build.VERSION.SDK_INT >= 26 && d instanceof android.graphics.drawable.AdaptiveIconDrawable) {
                android.graphics.drawable.AdaptiveIconDrawable a = (android.graphics.drawable.AdaptiveIconDrawable) d;
                int pad = n / 4; // the layers are 1.5× the visible part
                for (android.graphics.drawable.Drawable layer : new android.graphics.drawable.Drawable[] {a.getBackground(), a.getForeground()}) {
                    if (layer == null) continue;
                    layer.setBounds(-pad, -pad, n + pad, n + pad);
                    layer.draw(c);
                }
            } else {
                d.setBounds(0, 0, n, n);
                d.draw(c);
            }
            java.io.ByteArrayOutputStream png = new java.io.ByteArrayOutputStream();
            b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, png);
            b.recycle();
            return android.util.Base64.encodeToString(png.toByteArray(), android.util.Base64.NO_WRAP);
        } catch (Throwable t) {
            return null;
        }
    }

    private boolean open(String pkg) {
        if (pkg.isEmpty() || pkg.contains(" ")) return false;
        PackageManager pm = getPackageManager();
        Intent i = pm.getLeanbackLaunchIntentForPackage(pkg);
        if (i == null) i = pm.getLaunchIntentForPackage(pkg);
        if (i == null) return false;
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
        try {
            startActivity(i);
            Alive.opened(this, pkg);
            return true;
        } catch (Exception e) {
            return false;
        }
    }
}
