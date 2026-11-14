package com.ansub.tvhome;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.ColorMatrix;
import android.graphics.ColorMatrixColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Outline;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.view.View;

// Liquid Glass, in the Apple style: the wallpaper behind the panel, blurred and a little more
// vivid, a faint white body, light pooling along the top inside, a rim of light that is brightest
// at the top-left and fades round the corners, and a darker line along the bottom for thickness.
//
// The blur is real but costs nothing while the TV runs: the wallpaper is drawn by us, so a small
// blurred copy of it is made once (and again when the wallpaper changes), and each panel shows
// the patch of it that sits behind the panel on screen.
final class Glass extends Drawable {
    private static Bitmap backdrop; // a small, blurred, more vivid copy of the wallpaper

    // Makes the blurred copy from the wallpaper. Call again whenever the wallpaper changes.
    static void setBackdrop(Bitmap wall) {
        if (wall == null) { backdrop = null; return; }
        int w = Math.max(8, wall.getWidth() / 16), h = Math.max(8, wall.getHeight() / 16);
        Bitmap small = Bitmap.createScaledBitmap(wall, w, h, true);
        int[] px = new int[w * h];
        small.getPixels(px, 0, w, 0, 0, w, h);
        for (int pass = 0; pass < 3; pass++) blur(px, w, h, 2);
        Bitmap blurred = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        blurred.setPixels(px, 0, w, 0, 0, w, h);
        // Glass lifts what's behind it: more saturated, a touch brighter.
        ColorMatrix cm = new ColorMatrix();
        cm.setSaturation(1.45f);
        ColorMatrix lift = new ColorMatrix(new float[] {
                1.08f, 0, 0, 0, 14,
                0, 1.08f, 0, 0, 14,
                0, 0, 1.08f, 0, 16,
                0, 0, 0, 1, 0});
        cm.postConcat(lift);
        Bitmap vivid = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Paint p = new Paint(Paint.FILTER_BITMAP_FLAG);
        p.setColorFilter(new ColorMatrixColorFilter(cm));
        new Canvas(vivid).drawBitmap(blurred, 0, 0, p);
        backdrop = vivid;
    }

    // A box blur, horizontal then vertical, on a small pixel array.
    private static void blur(int[] px, int w, int h, int r) {
        int[] out = new int[px.length];
        for (int y = 0; y < h; y++) boxLine(px, out, y * w, 1, w, r);
        for (int x = 0; x < w; x++) boxLine(out, px, x, w, h, r);
    }

    private static void boxLine(int[] in, int[] out, int start, int step, int n, int r) {
        for (int i = 0; i < n; i++) {
            int a = 0, rr = 0, g = 0, b = 0, k = 0;
            for (int j = Math.max(0, i - r); j <= Math.min(n - 1, i + r); j++) {
                int c = in[start + j * step];
                a += c >>> 24; rr += (c >> 16) & 255; g += (c >> 8) & 255; b += c & 255; k++;
            }
            out[start + i * step] = ((a / k) << 24) | ((rr / k) << 16) | ((g / k) << 8) | (b / k);
        }
    }

    private final View host;
    private final float radius;
    private boolean lit; // focused: brighter body and rim
    private final Paint img = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint rim = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path clip = new Path(), edge = new Path();
    private final RectF r = new RectF(), inner = new RectF();
    private final Rect src = new Rect();
    private final int[] loc = new int[2];

    Glass(View host, float radius) {
        this.host = host;
        this.radius = radius;
        rim.setStyle(Paint.Style.STROKE);
    }

    void setLit(boolean on) {
        if (lit == on) return;
        lit = on;
        invalidateSelf();
    }

    @Override
    public void draw(Canvas c) {
        Rect b = getBounds();
        if (b.isEmpty()) return;
        r.set(b);
        clip.reset();
        clip.addRoundRect(r, radius, radius, Path.Direction.CW);
        c.save();
        c.clipPath(clip);

        // What's behind the panel, frosted, and bent like a lens: the middle is magnified a touch,
        // and a band along the edge shows what lies just beyond the panel, squeezed in, the way
        // thick glass bends light at its rim.
        Bitmap bd = backdrop;
        View root = host.getRootView();
        if (bd != null && root != null && root.getWidth() > 0 && root.getHeight() > 0) {
            host.getLocationInWindow(loc);
            float sx = bd.getWidth() / (float) root.getWidth(), sy = bd.getHeight() / (float) root.getHeight();
            float x0 = (loc[0] + b.left) * sx, y0 = (loc[1] + b.top) * sy;
            float x1 = (loc[0] + b.right) * sx, y1 = (loc[1] + b.bottom) * sy;
            // the middle: magnified about 5%
            float mx = (x1 - x0) * 0.025f, my = (y1 - y0) * 0.025f;
            src.set(Math.round(x0 + mx), Math.round(y0 + my), Math.round(x1 - mx), Math.round(y1 - my));
            c.drawBitmap(bd, src, b, img);
            // the rim: bands whose picture reaches out past the panel's edge, stacked so the bend
            // is strongest at the very edge and fades smoothly into the middle (no hard line)
            float e = Math.min(radius * 0.8f, Math.min(b.width(), b.height()) * 0.2f);
            if (e > 2) {
                float ox = e * 1.6f * sx, oy = e * 1.6f * sy;
                src.set(Math.round(x0 - ox), Math.round(y0 - oy), Math.round(x1 + ox), Math.round(y1 + oy));
                fill.setShader(null);
                int steps = 5;
                for (int i = 1; i <= steps; i++) {
                    float d = e * i / steps; // this band reaches in this far
                    c.save();
                    edge.reset();
                    edge.setFillType(Path.FillType.EVEN_ODD);
                    edge.addRoundRect(r, radius, radius, Path.Direction.CW);
                    inner.set(r.left + d, r.top + d, r.right - d, r.bottom - d);
                    float ir = Math.max(0, radius - d);
                    edge.addRoundRect(inner, ir, ir, Path.Direction.CW);
                    c.clipPath(edge);
                    img.setAlpha(64);
                    c.drawBitmap(bd, src, b, img);
                    // a little brightening where the glass is thickest
                    fill.setColor(lit ? 0x08FFFFFF : 0x05FFFFFF);
                    c.drawRect(r, fill);
                    c.restore();
                }
                img.setAlpha(255);
            }
        }

        // The glass itself: a faint white body, and light pooling along the top inside.
        fill.setShader(null);
        fill.setColor(lit ? 0x2EFFFFFF : 0x17FFFFFF);
        c.drawRect(r, fill);
        fill.setShader(new LinearGradient(0, b.top, 0, b.top + b.height() * 0.5f,
                new int[] {lit ? 0x40FFFFFF : 0x24FFFFFF, 0x00FFFFFF}, null, Shader.TileMode.CLAMP));
        c.drawRect(r, fill);
        // A darker line inside the bottom edge, for the glass's thickness.
        fill.setShader(new LinearGradient(0, b.bottom - Math.min(radius, b.height() * 0.25f), 0, b.bottom,
                new int[] {0x00000000, 0x1F000000}, null, Shader.TileMode.CLAMP));
        c.drawRect(r, fill);
        fill.setShader(null);
        c.restore();

        // The rim of light: brightest at the top-left, fading round the corners.
        float sw = Math.max(1.5f, radius / 22f);
        rim.setStrokeWidth(sw);
        r.inset(sw / 2, sw / 2);
        rim.setShader(new LinearGradient(b.left, b.top, b.right, b.bottom,
                new int[] {lit ? 0xE6FFFFFF : 0x99FFFFFF, 0x14FFFFFF, 0x14FFFFFF, lit ? 0x80FFFFFF : 0x4DFFFFFF},
                new float[] {0f, 0.35f, 0.7f, 1f}, Shader.TileMode.CLAMP));
        c.drawRoundRect(r, radius, radius, rim);
    }

    @Override
    public void getOutline(Outline o) {
        o.setRoundRect(getBounds(), radius);
    }

    @Override public void setAlpha(int a) { img.setAlpha(a); }
    @Override public void setColorFilter(ColorFilter cf) {}
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
