package com.playforge.physicstests;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.view.View;

import java.util.Locale;

public class PerfGraphView extends View {
    public static final int[] ENGINE_COLORS = new int[] {
        Color.rgb(34, 211, 96),   // Havok 2025 (Green)
        Color.rgb(6, 206, 245),   // Jolt-Forge (Cyan)
        Color.rgb(59, 130, 246),  // Jolt-Stock (Blue)
        Color.rgb(192, 100, 255)  // Bullet 2.76 (Purple)
    };

    private final float[][] histories = new float[4][];
    private final boolean[] enabled = new boolean[4];
    private final String[] names = new String[] { "Havok", "Forge", "Stock", "Bullet" };
    private final float[] lastStep = new float[4];

    private final Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint borderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint gridPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint linePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF panelRect = new RectF();
    private final Path linePath = new Path();
    private final float dp;

    public PerfGraphView(Context ctx) {
        super(ctx);
        dp = ctx.getResources().getDisplayMetrics().density;

        bgPaint.setColor(Color.argb(215, 8, 13, 24));
        bgPaint.setStyle(Paint.Style.FILL);

        borderPaint.setColor(Color.argb(160, 100, 116, 139));
        borderPaint.setStyle(Paint.Style.STROKE);
        borderPaint.setStrokeWidth(1.2f * dp);

        gridPaint.setColor(Color.argb(65, 148, 163, 184));
        gridPaint.setStyle(Paint.Style.STROKE);
        gridPaint.setStrokeWidth(1f * dp);

        linePaint.setStyle(Paint.Style.STROKE);
        linePaint.setStrokeWidth(2.0f * dp);
        linePaint.setStrokeJoin(Paint.Join.ROUND);

        textPaint.setTextSize(10f * dp);
        textPaint.setFakeBoldText(true);
    }

    public void updateData(boolean[] engEnabled, String[] engNames, float[] engSteps, float[][] engHist) {
        for (int i = 0; i < 4; i++) {
            enabled[i] = engEnabled[i];
            names[i] = engNames[i];
            lastStep[i] = engSteps[i];
            histories[i] = engHist[i];
        }
        invalidate();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        float w = getWidth();
        float h = getHeight();
        if (w < 60 || h < 40) return;

        panelRect.set(2 * dp, 2 * dp, w - 2 * dp, h - 2 * dp);
        canvas.drawRoundRect(panelRect, 8 * dp, 8 * dp, bgPaint);
        canvas.drawRoundRect(panelRect, 8 * dp, 8 * dp, borderPaint);

        float maxVal = 0.25f;
        int maxLen = 0;
        for (int i = 0; i < 4; i++) {
            if (!enabled[i] || histories[i] == null) continue;
            if (histories[i].length > maxLen) maxLen = histories[i].length;
            for (float v : histories[i]) {
                if (v > maxVal) maxVal = v;
            }
        }
        maxVal *= 1.15f;

        float padL = 10 * dp;
        float padR = 52 * dp;
        float padT = 22 * dp;
        float padB = 10 * dp;
        float plotW = Math.max(10f, w - padL - padR);
        float plotH = Math.max(10f, h - padT - padB);

        // Horizontal Y-axis gridlines & right-side ticks
        textPaint.setTextAlign(Paint.Align.RIGHT);
        textPaint.setColor(Color.rgb(160, 180, 205));
        textPaint.setTextSize(9.5f * dp);
        float[] fracs = new float[] { 0f, 0.25f, 0.50f, 0.75f, 1.0f };
        for (float f : fracs) {
            float y = padT + plotH * (1f - f);
            canvas.drawLine(padL, y, w - padR, y, gridPaint);
            float val = maxVal * f;
            String lbl = (val < 1f)
                ? String.format(Locale.US, "%.2fms", val)
                : String.format(Locale.US, "%.1fms", val);
            canvas.drawText(lbl, w - 6 * dp, y + 3.5f * dp, textPaint);
        }

        // Curves
        if (maxLen >= 2) {
            for (int i = 0; i < 4; i++) {
                float[] arr = histories[i];
                if (!enabled[i] || arr == null || arr.length < 2) continue;
                linePath.reset();
                for (int k = 0; k < arr.length; k++) {
                    float x = padL + ((float) k / Math.max(1, maxLen - 1)) * plotW;
                    float y = padT + plotH - (arr[k] / maxVal) * plotH;
                    y = Math.max(padT, Math.min(padT + plotH, y));
                    if (k == 0) linePath.moveTo(x, y);
                    else linePath.lineTo(x, y);
                }
                linePaint.setColor(ENGINE_COLORS[i]);
                canvas.drawPath(linePath, linePaint);
            }
        }

        // Top header & inline legend
        textPaint.setTextAlign(Paint.Align.LEFT);
        textPaint.setTextSize(10f * dp);
        textPaint.setColor(Color.rgb(210, 224, 240));
        String hdr = String.format(Locale.US, "Step Graph (max %.2fms · %df)", maxVal, maxLen);
        canvas.drawText(hdr, padL, 15 * dp, textPaint);

        float lx = padL + textPaint.measureText(hdr) + 12 * dp;
        for (int i = 0; i < 4; i++) {
            if (!enabled[i]) continue;
            String seg = String.format(Locale.US, "[%s %.2fms]", names[i], lastStep[i]);
            float tw = textPaint.measureText(seg);
            if (lx + tw > w - padR) break;
            textPaint.setColor(ENGINE_COLORS[i]);
            canvas.drawText(seg, lx, 15 * dp, textPaint);
            lx += tw + 10 * dp;
        }
    }
}
