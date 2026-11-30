package com.playforge.physicstests;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.MotionEvent;
import android.view.View;

import java.util.Locale;

/**
 * Full-viewport touch overlay providing:
 * - Single-finger drag: 3D camera look rotation (yaw/pitch)
 * - Two-finger pinch: camera dolly zoom
 * - Long-press (hold -> release): 10% -> 100% (2.0s MAX) circular charge blast across ALL active engines
 * - Bottom-left virtual thumbstick + Up(E)/Down(Q) buttons: smooth 3D Fly movement
 * - Bottom-right virtual thumbstick (LOOK): smooth continuous 3D camera yaw/pitch rotation
 */
public class TouchOverlayView extends View {
    public interface Listener {
        void onCameraLook(float dx, float dy);
        void onCameraFly(float fwd, float right, float up, float dtSec);
        void onCameraZoom(float delta);
        void onBlastDetonate(float x, float y, float charge);
    }

    private static final float CHARGE_MIN = 0.10f;
    private static final float CHARGE_MAX_MS = 2000.0f;
    private static final long LONG_PRESS_START_MS = 220L;
    // Right LOOK thumbstick angular speed expressed in androidGlesCameraLook px/sec (0.22 deg/px => ~110 deg/s yaw, ~80 deg/s pitch)
    private static final float LOOK_STICK_YAW_PX_PER_SEC = 500.0f;
    private static final float LOOK_STICK_PITCH_PX_PER_SEC = 365.0f;
    private static final float LOOK_STICK_DEADZONE = 0.06f;

    private final Listener listener;
    private final float dp;
    private final Handler handler = new Handler(Looper.getMainLooper());

    // Virtual fly thumbstick (bottom-left) + Up/Down buttons
    private float stickCx, stickCy, stickOuterR, stickInnerR;
    private float btnUpCx, btnUpCy, btnDnCx, btnDnCy, btnR;
    private int stickPointerId = -1;
    private float stickFwd = 0f, stickRight = 0f;
    private int upPointerId = -1, dnPointerId = -1;

    // Virtual camera rotation thumbstick (bottom-right)
    private float lookStickCx, lookStickCy;
    private int lookStickPointerId = -1;
    private float lookStickX = 0f, lookStickY = 0f;

    // Camera look / pinch / charge-blast pointers
    private int lookPointerId = -1;
    private float lookStartX, lookStartY, lookLastX, lookLastY, lookMoved;
    private long lookDownMs = 0;
    private boolean charging = false;
    private long chargeStartMs = 0;
    private float chargeX, chargeY;

    private int pinchPointerId = -1;
    private float lastPinchDist = 0f;

    private long lastTickMs = 0;

    private final Paint stickBgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint stickBorderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint stickKnobPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint lookStickBorderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint lookStickKnobPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint lookStickTickPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint btnTextPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint ringTrackPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint ringArcPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint pillBgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint pillTextPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF arcRect = new RectF();
    private final RectF pillRect = new RectF();

    private static float shapeLookAxis(float v) {
        float mag = Math.abs(v);
        if (mag <= LOOK_STICK_DEADZONE) return 0f;
        float norm = (mag - LOOK_STICK_DEADZONE) / (1f - LOOK_STICK_DEADZONE);
        float curved = 0.40f * norm + 0.60f * norm * norm;
        return (v >= 0f) ? curved : -curved;
    }

    private final Runnable tickRunnable = new Runnable() {
        @Override
        public void run() {
            long now = SystemClock.uptimeMillis();
            float dt = (lastTickMs > 0) ? Math.min(0.05f, (now - lastTickMs) / 1000f) : 0.016f;
            lastTickMs = now;

            // Start long-press charge automatically if finger stays still for >= LONG_PRESS_START_MS
            if (lookPointerId != -1 && pinchPointerId == -1 && !charging && lookMoved < 18f * dp) {
                if ((now - lookDownMs) >= LONG_PRESS_START_MS) {
                    charging = true;
                    chargeStartMs = now;
                    chargeX = lookLastX;
                    chargeY = lookLastY;
                }
            }

            float upAxis = (upPointerId != -1 ? 1f : 0f) - (dnPointerId != -1 ? 1f : 0f);
            if (Math.abs(stickFwd) > 0.02f || Math.abs(stickRight) > 0.02f || Math.abs(upAxis) > 0.02f) {
                listener.onCameraFly(stickFwd, stickRight, upAxis, dt);
            }

            float yawAxis = shapeLookAxis(lookStickX);
            float pitchAxis = shapeLookAxis(lookStickY);
            if (yawAxis != 0f || pitchAxis != 0f) {
                listener.onCameraLook(
                    yawAxis * LOOK_STICK_YAW_PX_PER_SEC * dt,
                    pitchAxis * LOOK_STICK_PITCH_PX_PER_SEC * dt);
            }

            if (charging) {
                invalidate();
            }
            handler.postDelayed(this, 16);
        }
    };

    public TouchOverlayView(Context ctx, Listener l) {
        super(ctx);
        this.listener = l;
        this.dp = ctx.getResources().getDisplayMetrics().density;

        stickBgPaint.setColor(Color.argb(110, 10, 16, 30));
        stickBgPaint.setStyle(Paint.Style.FILL);

        stickBorderPaint.setColor(Color.argb(175, 148, 163, 184));
        stickBorderPaint.setStyle(Paint.Style.STROKE);
        stickBorderPaint.setStrokeWidth(1.6f * dp);

        stickKnobPaint.setColor(Color.argb(215, 56, 189, 248));
        stickKnobPaint.setStyle(Paint.Style.FILL);

        lookStickBorderPaint.setColor(Color.argb(185, 251, 191, 36));
        lookStickBorderPaint.setStyle(Paint.Style.STROKE);
        lookStickBorderPaint.setStrokeWidth(1.6f * dp);

        lookStickKnobPaint.setColor(Color.argb(215, 251, 191, 36));
        lookStickKnobPaint.setStyle(Paint.Style.FILL);

        lookStickTickPaint.setColor(Color.argb(150, 253, 224, 71));
        lookStickTickPaint.setStyle(Paint.Style.STROKE);
        lookStickTickPaint.setStrokeWidth(1.4f * dp);
        lookStickTickPaint.setStrokeCap(Paint.Cap.ROUND);

        btnTextPaint.setColor(Color.WHITE);
        btnTextPaint.setTextSize(12f * dp);
        btnTextPaint.setFakeBoldText(true);
        btnTextPaint.setTextAlign(Paint.Align.CENTER);

        ringTrackPaint.setColor(Color.argb(190, 10, 16, 30));
        ringTrackPaint.setStyle(Paint.Style.STROKE);
        ringTrackPaint.setStrokeWidth(7f * dp);

        ringArcPaint.setStyle(Paint.Style.STROKE);
        ringArcPaint.setStrokeWidth(6f * dp);
        ringArcPaint.setStrokeCap(Paint.Cap.ROUND);

        pillBgPaint.setColor(Color.argb(225, 10, 16, 30));
        pillBgPaint.setStyle(Paint.Style.FILL);

        pillTextPaint.setTextSize(12f * dp);
        pillTextPaint.setFakeBoldText(true);
        pillTextPaint.setTextAlign(Paint.Align.CENTER);
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        lastTickMs = SystemClock.uptimeMillis();
        handler.post(tickRunnable);
    }

    @Override
    protected void onDetachedFromWindow() {
        handler.removeCallbacks(tickRunnable);
        super.onDetachedFromWindow();
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        stickOuterR = 46f * dp;
        stickInnerR = 18f * dp;
        // Position both virtual thumbsticks cleanly above the bottom performance graph
        float baseBottom = h - 132f * dp;
        stickCx = 66f * dp;
        stickCy = Math.max(150f * dp, baseBottom);

        lookStickCx = Math.max(stickCx + stickOuterR * 3.5f, w - 66f * dp);
        lookStickCy = stickCy;

        btnR = 20f * dp;
        btnUpCx = stickCx + stickOuterR + 30f * dp;
        btnUpCy = stickCy - 24f * dp;
        btnDnCx = btnUpCx;
        btnDnCy = stickCy + 24f * dp;
    }

    private float computeCharge(long holdMs) {
        float raw = Math.max(0f, Math.min(1f, holdMs / CHARGE_MAX_MS));
        return CHARGE_MIN + (1f - CHARGE_MIN) * raw;
    }

    private static float dist(float x1, float y1, float x2, float y2) {
        return (float) Math.hypot(x1 - x2, y1 - y2);
    }

    @Override
    public boolean onTouchEvent(MotionEvent ev) {
        int action = ev.getActionMasked();
        int idx = ev.getActionIndex();
        int pid = ev.getPointerId(idx);
        float px = ev.getX(idx);
        float py = ev.getY(idx);

        switch (action) {
            case MotionEvent.ACTION_DOWN:
            case MotionEvent.ACTION_POINTER_DOWN: {
                if (stickPointerId == -1 && dist(px, py, stickCx, stickCy) <= stickOuterR * 1.35f) {
                    stickPointerId = pid;
                    updateStick(px, py);
                    invalidate();
                    return true;
                }
                if (lookStickPointerId == -1 && dist(px, py, lookStickCx, lookStickCy) <= stickOuterR * 1.35f) {
                    lookStickPointerId = pid;
                    updateLookStick(px, py);
                    invalidate();
                    return true;
                }
                if (upPointerId == -1 && dist(px, py, btnUpCx, btnUpCy) <= btnR * 1.35f) {
                    upPointerId = pid;
                    invalidate();
                    return true;
                }
                if (dnPointerId == -1 && dist(px, py, btnDnCx, btnDnCy) <= btnR * 1.35f) {
                    dnPointerId = pid;
                    invalidate();
                    return true;
                }
                if (lookPointerId == -1) {
                    lookPointerId = pid;
                    lookStartX = lookLastX = px;
                    lookStartY = lookLastY = py;
                    lookMoved = 0f;
                    lookDownMs = SystemClock.uptimeMillis();
                    charging = false;
                } else if (pinchPointerId == -1) {
                    pinchPointerId = pid;
                    charging = false;
                    int lIdx = ev.findPointerIndex(lookPointerId);
                    if (lIdx >= 0) {
                        lastPinchDist = dist(ev.getX(lIdx), ev.getY(lIdx), px, py);
                    }
                    invalidate();
                }
                return true;
            }
            case MotionEvent.ACTION_MOVE: {
                for (int i = 0; i < ev.getPointerCount(); i++) {
                    int id = ev.getPointerId(i);
                    float x = ev.getX(i);
                    float y = ev.getY(i);
                    if (id == stickPointerId) {
                        updateStick(x, y);
                        invalidate();
                    } else if (id == lookStickPointerId) {
                        updateLookStick(x, y);
                        invalidate();
                    } else if (id == lookPointerId && pinchPointerId == -1) {
                        float dx = x - lookLastX;
                        float dy = y - lookLastY;
                        lookMoved += (float) Math.hypot(dx, dy);
                        lookLastX = x;
                        lookLastY = y;
                        if (charging) {
                            chargeX = x;
                            chargeY = y;
                            invalidate();
                        } else if (lookMoved >= 10f * dp) {
                            listener.onCameraLook(dx, dy);
                        }
                    }
                }
                if (lookPointerId != -1 && pinchPointerId != -1) {
                    int i0 = ev.findPointerIndex(lookPointerId);
                    int i1 = ev.findPointerIndex(pinchPointerId);
                    if (i0 >= 0 && i1 >= 0) {
                        float curDist = dist(ev.getX(i0), ev.getY(i0), ev.getX(i1), ev.getY(i1));
                        if (lastPinchDist > 1f) {
                            float delta = (curDist - lastPinchDist) / (36f * dp);
                            listener.onCameraZoom(delta);
                        }
                        lastPinchDist = curDist;
                    }
                }
                return true;
            }
            case MotionEvent.ACTION_CANCEL: {
                stickPointerId = -1;
                stickFwd = 0f;
                stickRight = 0f;
                lookStickPointerId = -1;
                lookStickX = 0f;
                lookStickY = 0f;
                upPointerId = -1;
                dnPointerId = -1;
                charging = false;
                lookPointerId = -1;
                pinchPointerId = -1;
                lastPinchDist = 0f;
                invalidate();
                return true;
            }
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_POINTER_UP: {
                if (pid == stickPointerId) {
                    stickPointerId = -1;
                    stickFwd = 0f;
                    stickRight = 0f;
                    invalidate();
                } else if (pid == lookStickPointerId) {
                    lookStickPointerId = -1;
                    lookStickX = 0f;
                    lookStickY = 0f;
                    invalidate();
                } else if (pid == upPointerId) {
                    upPointerId = -1;
                    invalidate();
                } else if (pid == dnPointerId) {
                    dnPointerId = -1;
                    invalidate();
                } else if (pid == lookPointerId) {
                    if (charging) {
                        long holdMs = Math.max(0L, SystemClock.uptimeMillis() - chargeStartMs);
                        float charge = computeCharge(holdMs);
                        listener.onBlastDetonate(chargeX, chargeY, charge);
                    }
                    charging = false;
                    lookPointerId = -1;
                    invalidate();
                } else if (pid == pinchPointerId) {
                    pinchPointerId = -1;
                    lastPinchDist = 0f;
                }
                return true;
            }
        }
        return true;
    }

    private void updateStick(float px, float py) {
        float dx = px - stickCx;
        float dy = py - stickCy;
        float d = (float) Math.hypot(dx, dy);
        if (d > stickOuterR && d > 1e-4f) {
            dx = dx * stickOuterR / d;
            dy = dy * stickOuterR / d;
        }
        stickRight = dx / stickOuterR;
        stickFwd = -dy / stickOuterR;
    }

    private void updateLookStick(float px, float py) {
        float dx = px - lookStickCx;
        float dy = py - lookStickCy;
        float d = (float) Math.hypot(dx, dy);
        if (d > stickOuterR && d > 1e-4f) {
            dx = dx * stickOuterR / d;
            dy = dy * stickOuterR / d;
        }
        lookStickX = dx / stickOuterR;
        lookStickY = dy / stickOuterR;
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);

        // 1. Virtual Fly Thumbstick (bottom-left, WASD)
        canvas.drawCircle(stickCx, stickCy, stickOuterR, stickBgPaint);
        canvas.drawCircle(stickCx, stickCy, stickOuterR, stickBorderPaint);
        float kx = stickCx + stickRight * (stickOuterR - stickInnerR * 0.6f);
        float ky = stickCy - stickFwd * (stickOuterR - stickInnerR * 0.6f);
        canvas.drawCircle(kx, ky, stickInnerR, stickKnobPaint);
        btnTextPaint.setTextSize(9f * dp);
        canvas.drawText("FLY", stickCx, stickCy + stickOuterR + 12f * dp, btnTextPaint);

        // 2. E (Up) / Q (Down) fly elevation buttons
        btnTextPaint.setTextSize(12f * dp);
        stickBgPaint.setColor(upPointerId != -1 ? Color.argb(190, 6, 182, 212) : Color.argb(120, 10, 16, 30));
        canvas.drawCircle(btnUpCx, btnUpCy, btnR, stickBgPaint);
        canvas.drawCircle(btnUpCx, btnUpCy, btnR, stickBorderPaint);
        canvas.drawText("▲E", btnUpCx, btnUpCy + 4.5f * dp, btnTextPaint);

        stickBgPaint.setColor(dnPointerId != -1 ? Color.argb(190, 6, 182, 212) : Color.argb(120, 10, 16, 30));
        canvas.drawCircle(btnDnCx, btnDnCy, btnR, stickBgPaint);
        canvas.drawCircle(btnDnCx, btnDnCy, btnR, stickBorderPaint);
        canvas.drawText("▼Q", btnDnCx, btnDnCy + 4.5f * dp, btnTextPaint);
        stickBgPaint.setColor(Color.argb(110, 10, 16, 30));

        // 3. Virtual Camera Rotation Thumbstick (bottom-right, LOOK yaw/pitch)
        canvas.drawCircle(lookStickCx, lookStickCy, stickOuterR, stickBgPaint);
        lookStickBorderPaint.setColor(lookStickPointerId != -1
            ? Color.argb(235, 251, 191, 36)
            : Color.argb(175, 148, 163, 184));
        canvas.drawCircle(lookStickCx, lookStickCy, stickOuterR, lookStickBorderPaint);

        // Subtle 4-way directional ticks inside the LOOK ring
        float tickIn = stickOuterR - 9f * dp;
        float tickOut = stickOuterR - 3.5f * dp;
        canvas.drawLine(lookStickCx, lookStickCy - tickOut, lookStickCx, lookStickCy - tickIn, lookStickTickPaint);
        canvas.drawLine(lookStickCx, lookStickCy + tickIn, lookStickCx, lookStickCy + tickOut, lookStickTickPaint);
        canvas.drawLine(lookStickCx - tickOut, lookStickCy, lookStickCx - tickIn, lookStickCy, lookStickTickPaint);
        canvas.drawLine(lookStickCx + tickIn, lookStickCy, lookStickCx + tickOut, lookStickCy, lookStickTickPaint);

        float lkx = lookStickCx + lookStickX * (stickOuterR - stickInnerR * 0.6f);
        float lky = lookStickCy + lookStickY * (stickOuterR - stickInnerR * 0.6f);
        canvas.drawCircle(lkx, lky, stickInnerR, lookStickKnobPaint);
        btnTextPaint.setTextSize(9f * dp);
        canvas.drawText("LOOK", lookStickCx, lookStickCy + stickOuterR + 12f * dp, btnTextPaint);

        // 3. Long-Press 10% -> 100% Charge Blast Circular Ring
        if (charging) {
            long holdMs = Math.max(0L, SystemClock.uptimeMillis() - chargeStartMs);
            float charge = computeCharge(holdMs);
            int pct = Math.round(charge * 100f);
            boolean isFull = charge >= 0.999f;

            int col = isFull ? Color.rgb(239, 68, 68)
                : (charge > 0.55f ? Color.rgb(249, 115, 22)
                : (charge > 0.25f ? Color.rgb(245, 158, 11) : Color.rgb(56, 189, 248)));

            float r = (isFull ? 36f : 32f) * dp;
            arcRect.set(chargeX - r, chargeY - r, chargeX + r, chargeY + r);
            canvas.drawCircle(chargeX, chargeY, r, ringTrackPaint);
            ringArcPaint.setColor(col);
            canvas.drawArc(arcRect, -90f, charge * 360f, false, ringArcPaint);

            String lbl = isFull
                ? String.format(Locale.US, "MAX 100%% (%.1fs)", holdMs / 1000f)
                : String.format(Locale.US, "BLAST %d%% (%.1fs)", pct, holdMs / 1000f);
            float tw = pillTextPaint.measureText(lbl) + 18f * dp;
            float px0 = Math.max(8f * dp, Math.min(getWidth() - tw - 8f * dp, chargeX - tw * 0.5f));
            float py0 = Math.max(8f * dp, chargeY - r - 30f * dp);
            pillRect.set(px0, py0, px0 + tw, py0 + 22f * dp);
            canvas.drawRoundRect(pillRect, 6f * dp, 6f * dp, pillBgPaint);
            pillTextPaint.setColor(col);
            canvas.drawText(lbl, px0 + tw * 0.5f, py0 + 15f * dp, pillTextPaint);
        }
    }
}
