package com.playforge.physicstests;

import android.app.Activity;
import android.app.AlertDialog;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.opengl.GLSurfaceView;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.opengles.GL10;

public class MainActivity extends Activity {
    private static class DemoInfo {
        int id;
        String category;
        String name;
        int frames;
    }

    private GLSurfaceView glView;
    private PerfGraphView graphView;
    private TouchOverlayView touchOverlay;

    private Button btnDemoPicker;
    private final Button[] btnEngines = new Button[4];
    private Button btnThreads;
    private Button btnSleep;
    private Button btnSolver;
    private Button btnPlay;
    private Button btnGraph;
    private TextView txtSpeedupBanner;
    private TextView txtBlastStatus;
    private LinearLayout cardsRow;

    private final View[] cardViews = new View[4];
    private final TextView[] cardTitle = new TextView[4];
    private final TextView[] cardBadge = new TextView[4];
    private final TextView[] cardMetrics = new TextView[4];
    private final TextView[] cardBodies = new TextView[4];

    private final List<DemoInfo> demos = new ArrayList<>();
    private final Handler uiHandler = new Handler(Looper.getMainLooper());

    private int curDemoIdx = 34;
    private int curThreads = 4;
    private boolean curSleep = false;
    private int curSolverPresetIdx = 4; // Default: Jolt 10/2 · Havok 4
    private int curJoltVel = 10;
    private int curJoltPos = 2;
    private int curHavokIters = 4;
    private boolean curPlaying = true;
    private boolean showGraph = true;
    private float dp;

    private static final int[] THREAD_CHOICES = new int[] { 1, 2, 4 };
    private static final String[] SOLVER_LABELS = new String[] {
        "Min   — Jolt 2/1  · Havok 1 it",
        "Low   — Jolt 4/1  · Havok 2 it",
        "Fast  — Jolt 6/1  · Havok 3 it",
        "Med   — Jolt 8/2  · Havok 4 it",
        "Default — Jolt 10/2 · Havok 4 it",
        "High  — Jolt 12/3 · Havok 6 it",
        "Ultra — Jolt 16/4 · Havok 8 it",
        "Max   — Jolt 20/4 · Havok 12 it"
    };
    private static final int[] SOLVER_JOLT_VEL = new int[] { 2, 4, 6, 8, 10, 12, 16, 20 };
    private static final int[] SOLVER_JOLT_POS = new int[] { 1, 1, 1, 2, 2, 3, 4, 4 };
    private static final int[] SOLVER_HAVOK_IT = new int[] { 1, 2, 3, 4, 4, 6, 8, 12 };
    private final int[] lastBtnState = new int[] { -1, -1, -1, -1 };
    private volatile long lastHudPostMs = 0L;
    private volatile boolean hudUiPending = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        dp = getResources().getDisplayMetrics().density;

        NativeBridge.nativeInit(getApplicationInfo().nativeLibraryDir);
        loadDemoCatalog();
        int intentDemo = getIntent().getIntExtra("demo", -1);
        if (intentDemo >= 0 && intentDemo < demos.size()) {
            curDemoIdx = intentDemo;
            NativeBridge.nativeSetDemo(curDemoIdx);
        }
        int intentJVel = getIntent().getIntExtra("jolt_vel", -1);
        int intentJPos = getIntent().getIntExtra("jolt_pos", -1);
        int intentHIt = getIntent().getIntExtra("havok_iters", -1);
        if (intentJVel > 0 || intentJPos > 0 || intentHIt > 0) {
            if (intentJVel > 0) curJoltVel = Math.max(1, Math.min(32, intentJVel));
            if (intentJPos > 0) curJoltPos = Math.max(1, Math.min(16, intentJPos));
            if (intentHIt > 0) curHavokIters = Math.max(1, Math.min(16, intentHIt));
            curSolverPresetIdx = -1;
            for (int i = 0; i < SOLVER_JOLT_VEL.length; i++) {
                if (SOLVER_JOLT_VEL[i] == curJoltVel && SOLVER_JOLT_POS[i] == curJoltPos && SOLVER_HAVOK_IT[i] == curHavokIters) {
                    curSolverPresetIdx = i;
                    break;
                }
            }
            NativeBridge.nativeSetSolverIterations(curJoltVel, curJoltPos, curHavokIters);
        }

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.rgb(11, 17, 32));

        // 1. OpenGL ES 3.0 3D Surface
        glView = new GLSurfaceView(this);
        glView.setEGLContextClientVersion(3);
        glView.setPreserveEGLContextOnPause(true);
        glView.setRenderer(new GLSurfaceView.Renderer() {
            @Override
            public void onSurfaceCreated(GL10 gl, EGLConfig config) {
                NativeBridge.nativeSurfaceCreated();
            }
            @Override
            public void onSurfaceChanged(GL10 gl, int width, int height) {
                NativeBridge.nativeSurfaceChanged(width, height);
            }
            @Override
            public void onDrawFrame(GL10 gl) {
                NativeBridge.nativeRenderFrame();
                // Phase-lock HUD/Graph UI updates strictly to post-physics/post-draw VSync idle window
                // so Android MainThread + HWUI RenderThread never preempt 4T physics workers mid-step!
                long nowMs = android.os.SystemClock.uptimeMillis();
                if (!hudUiPending && (nowMs - lastHudPostMs) >= 250L) {
                    lastHudPostMs = nowMs;
                    hudUiPending = true;
                    final String snap = NativeBridge.nativeGetHudStateJson();
                    uiHandler.post(() -> {
                        try {
                            applyHudJson(snap);
                        } finally {
                            hudUiPending = false;
                        }
                    });
                }
            }
        });
        glView.setRenderMode(GLSurfaceView.RENDERMODE_CONTINUOUSLY);
        root.addView(glView, new FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        // 2. Touch Overlay (Look + Left Fly / Right Look Thumbsticks + Long-Press 10%-100% Charge Blast)
        touchOverlay = new TouchOverlayView(this, new TouchOverlayView.Listener() {
            @Override
            public void onCameraLook(float dx, float dy) {
                NativeBridge.nativeCameraLook(dx, dy);
            }
            @Override
            public void onCameraFly(float fwd, float right, float up, float dtSec) {
                NativeBridge.nativeCameraFly(fwd, right, up, dtSec);
            }
            @Override
            public void onCameraZoom(float delta) {
                NativeBridge.nativeCameraZoom(delta);
            }
            @Override
            public void onBlastDetonate(float x, float y, float charge) {
                glView.queueEvent(() -> NativeBridge.nativeTriggerBlast(x, y, charge));
            }
        });
        root.addView(touchOverlay, new FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        // 3. Top Control Bar + Speedup Banner + Per-Engine Summary Cards
        LinearLayout topStack = new LinearLayout(this);
        topStack.setOrientation(LinearLayout.VERTICAL);
        topStack.setPadding(dp(6), dp(6), dp(6), 0);

        topStack.addView(buildToolbar());

        // Fastest vs Slowest emerald pill banner
        txtSpeedupBanner = new TextView(this);
        txtSpeedupBanner.setTextColor(Color.rgb(52, 245, 175));
        txtSpeedupBanner.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
        txtSpeedupBanner.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        txtSpeedupBanner.setPadding(dp(12), dp(4), dp(12), dp(4));
        txtSpeedupBanner.setBackground(makeRoundedBg(Color.argb(225, 9, 28, 36), Color.rgb(16, 185, 129), dp(14)));
        txtSpeedupBanner.setVisibility(View.GONE);
        LinearLayout.LayoutParams banLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        banLp.gravity = Gravity.CENTER_HORIZONTAL;
        banLp.topMargin = dp(4);
        topStack.addView(txtSpeedupBanner, banLp);

        // Per-Engine Summary Cards Row (horizontally scrollable on small phones)
        HorizontalScrollView cardsScroll = new HorizontalScrollView(this);
        cardsScroll.setHorizontalScrollBarEnabled(false);
        cardsRow = new LinearLayout(this);
        cardsRow.setOrientation(LinearLayout.HORIZONTAL);
        for (int i = 0; i < 4; i++) {
            cardViews[i] = buildEngineCard(i);
            cardsRow.addView(cardViews[i]);
        }
        cardsScroll.addView(cardsRow);
        LinearLayout.LayoutParams cardsLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        cardsLp.topMargin = dp(4);
        topStack.addView(cardsScroll, cardsLp);

        txtBlastStatus = new TextView(this);
        txtBlastStatus.setTextColor(Color.rgb(255, 175, 65));
        txtBlastStatus.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f);
        txtBlastStatus.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        txtBlastStatus.setPadding(dp(6), dp(2), dp(6), dp(2));
        txtBlastStatus.setVisibility(View.GONE);
        topStack.addView(txtBlastStatus);

        root.addView(topStack, new FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP));

        // 4. Bottom Real-Time Performance Graph (ON by default)
        graphView = new PerfGraphView(this);
        FrameLayout.LayoutParams gLp = new FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, dp(108), Gravity.BOTTOM);
        gLp.setMargins(dp(8), 0, dp(8), dp(6));
        root.addView(graphView, gLp);

        setContentView(root);
        applyImmersiveMode();
        updateDemoButtonTitle();
    }

    private View buildToolbar() {
        HorizontalScrollView hsv = new HorizontalScrollView(this);
        hsv.setHorizontalScrollBarEnabled(false);
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(4), dp(3), dp(4), dp(3));
        row.setBackground(makeRoundedBg(Color.argb(215, 12, 18, 32), Color.argb(140, 71, 85, 105), dp(8)));

        Button btnPrev = makeMiniBtn("◀", Color.rgb(30, 41, 59));
        btnPrev.setOnClickListener(v -> selectDemo((curDemoIdx - 1 + Math.max(1, demos.size())) % Math.max(1, demos.size())));
        row.addView(btnPrev);

        btnDemoPicker = makeMiniBtn("#34 Demo", Color.rgb(30, 58, 138));
        btnDemoPicker.setOnClickListener(v -> showDemoDialog());
        row.addView(btnDemoPicker);

        Button btnNext = makeMiniBtn("▶", Color.rgb(30, 41, 59));
        btnNext.setOnClickListener(v -> selectDemo((curDemoIdx + 1) % Math.max(1, demos.size())));
        row.addView(btnNext);

        String[] engShort = new String[] { "Havok", "Forge", "Stock", "Bullet" };
        for (int i = 0; i < 4; i++) {
            final int idx = i;
            Button b = makeMiniBtn(engShort[i], Color.rgb(30, 41, 59));
            b.setOnClickListener(v -> NativeBridge.nativeToggleEngine(idx));
            btnEngines[i] = b;
            row.addView(b);
        }

        btnThreads = makeMiniBtn("4T", Color.rgb(30, 41, 59));
        btnThreads.setOnClickListener(v -> {
            int next = THREAD_CHOICES[0];
            for (int i = 0; i < THREAD_CHOICES.length; i++) {
                if (THREAD_CHOICES[i] == curThreads) {
                    next = THREAD_CHOICES[(i + 1) % THREAD_CHOICES.length];
                    break;
                }
            }
            curThreads = next;
            NativeBridge.nativeSetThreads(curThreads);
            btnThreads.setText(curThreads + "T");
        });
        row.addView(btnThreads);

        btnSleep = makeMiniBtn("Sleep:OFF", Color.rgb(30, 41, 59));
        btnSleep.setOnClickListener(v -> {
            curSleep = !curSleep;
            NativeBridge.nativeSetSleep(curSleep);
            btnSleep.setText(curSleep ? "Sleep:ON" : "Sleep:OFF");
        });
        row.addView(btnSleep);

        btnSolver = makeMiniBtn("Iter:10/2·H4 ▾", Color.rgb(30, 41, 59));
        btnSolver.setOnClickListener(v -> showSolverDialog());
        updateSolverButtonStyle();
        row.addView(btnSolver);

        btnPlay = makeMiniBtn("⏸", Color.rgb(30, 41, 59));
        btnPlay.setOnClickListener(v -> {
            curPlaying = !curPlaying;
            NativeBridge.nativeSetPlaying(curPlaying);
            btnPlay.setText(curPlaying ? "⏸" : "▶");
        });
        row.addView(btnPlay);

        Button btnStep = makeMiniBtn("+1F", Color.rgb(30, 41, 59));
        btnStep.setOnClickListener(v -> {
            curPlaying = false;
            btnPlay.setText("▶");
            NativeBridge.nativeStepOnce();
        });
        row.addView(btnStep);

        Button btnReset = makeMiniBtn("↺", Color.rgb(30, 41, 59));
        btnReset.setOnClickListener(v -> NativeBridge.nativeReset());
        row.addView(btnReset);

        Button btnCam = makeMiniBtn("🎥", Color.rgb(30, 41, 59));
        btnCam.setOnClickListener(v -> NativeBridge.nativeResetCamera());
        row.addView(btnCam);

        btnGraph = makeMiniBtn("Graph:ON", Color.rgb(15, 76, 92));
        btnGraph.setOnClickListener(v -> {
            showGraph = !showGraph;
            graphView.setVisibility(showGraph ? View.VISIBLE : View.GONE);
            btnGraph.setText(showGraph ? "Graph:ON" : "Graph:OFF");
        });
        row.addView(btnGraph);

        hsv.addView(row);
        return hsv;
    }

    private View buildEngineCard(int idx) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(8), dp(5), dp(8), dp(5));
        card.setBackground(makeRoundedBg(Color.argb(215, 10, 15, 28), PerfGraphView.ENGINE_COLORS[idx], dp(7)));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(dp(238), LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.rightMargin = dp(6);
        card.setLayoutParams(lp);

        LinearLayout hdr = new LinearLayout(this);
        hdr.setOrientation(LinearLayout.HORIZONTAL);
        hdr.setGravity(Gravity.CENTER_VERTICAL);

        TextView title = new TextView(this);
        title.setTextColor(PerfGraphView.ENGINE_COLORS[idx]);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
        hdr.addView(title, tlp);

        TextView badge = new TextView(this);
        badge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 9.5f);
        badge.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        hdr.addView(badge);
        card.addView(hdr);

        TextView lblRow = new TextView(this);
        lblRow.setText("STEP     MEAN     P50      P95");
        lblRow.setTextColor(Color.rgb(148, 163, 184));
        lblRow.setTextSize(TypedValue.COMPLEX_UNIT_SP, 8.5f);
        lblRow.setTypeface(Typeface.MONOSPACE);
        card.addView(lblRow);

        TextView met = new TextView(this);
        met.setTextColor(Color.WHITE);
        met.setTextSize(TypedValue.COMPLEX_UNIT_SP, 9.8f);
        met.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        met.setSingleLine(true);
        card.addView(met);

        TextView bod = new TextView(this);
        bod.setTextColor(Color.rgb(190, 206, 224));
        bod.setTextSize(TypedValue.COMPLEX_UNIT_SP, 9f);
        bod.setTypeface(Typeface.MONOSPACE);
        card.addView(bod);

        cardTitle[idx] = title;
        cardBadge[idx] = badge;
        cardMetrics[idx] = met;
        cardBodies[idx] = bod;
        card.setVisibility(View.GONE);
        return card;
    }

    private Button makeMiniBtn(String text, int bgColor) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(Color.WHITE);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setMinHeight(0);
        b.setMinimumHeight(0);
        b.setPadding(dp(8), dp(4), dp(8), dp(4));
        b.setBackground(makeRoundedBg(bgColor, Color.argb(140, 100, 116, 139), dp(6)));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.rightMargin = dp(4);
        b.setLayoutParams(lp);
        return b;
    }

    private GradientDrawable makeRoundedBg(int fillColor, int strokeColor, int radiusPx) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(fillColor);
        d.setStroke(Math.max(1, dp(1)), strokeColor);
        d.setCornerRadius(radiusPx);
        return d;
    }

    private int dp(int v) {
        return Math.round(v * dp);
    }

    private void loadDemoCatalog() {
        demos.clear();
        try {
            JSONArray arr = new JSONArray(NativeBridge.nativeGetDemoCatalogJson());
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.getJSONObject(i);
                DemoInfo d = new DemoInfo();
                d.id = o.getInt("id");
                d.category = o.getString("category");
                d.name = o.getString("name");
                d.frames = o.getInt("frames");
                demos.add(d);
            }
            android.util.Log.i("PT_UI", "Loaded demo catalog: count=" + demos.size());
        } catch (Exception e) {
            android.util.Log.e("PT_UI", "loadDemoCatalog failed", e);
        }
    }

    private void selectDemo(int idx) {
        curDemoIdx = idx;
        NativeBridge.nativeSetDemo(idx);
        updateDemoButtonTitle();
    }

    private void updateDemoButtonTitle() {
        String name = "Demo #" + curDemoIdx;
        if (curDemoIdx >= 0 && curDemoIdx < demos.size()) {
            DemoInfo d = demos.get(curDemoIdx);
            name = "#" + d.id + " " + d.name;
            if (name.length() > 23) name = name.substring(0, 22) + "…";
        }
        btnDemoPicker.setText(name + " ▾");
    }

    private void showDemoDialog() {
        String[] labels = new String[demos.size()];
        for (int i = 0; i < demos.size(); i++) {
            DemoInfo d = demos.get(i);
            labels[i] = String.format(Locale.US, "#%02d [%s] %s", d.id, d.category, d.name);
        }
        new AlertDialog.Builder(this)
            .setTitle("Select Demo (" + demos.size() + " tests · v2.92)")
            .setSingleChoiceItems(labels, curDemoIdx, (dlg, which) -> {
                selectDemo(which);
                dlg.dismiss();
            })
            .setNegativeButton("Close", null)
            .show();
    }

    private void updateSolverButtonStyle() {
        if (btnSolver == null) return;
        boolean isDef = (curJoltVel == 10 && curJoltPos == 2 && curHavokIters == 4);
        btnSolver.setText(String.format(Locale.US, "Iter:%d/%d·H%d ▾", curJoltVel, curJoltPos, curHavokIters));
        if (isDef) {
            btnSolver.setBackground(makeRoundedBg(Color.rgb(30, 41, 59), Color.argb(140, 100, 116, 139), dp(6)));
        } else {
            btnSolver.setBackground(makeRoundedBg(Color.rgb(71, 48, 15), Color.rgb(245, 184, 51), dp(6)));
        }
    }

    private void showSolverDialog() {
        new AlertDialog.Builder(this)
            .setTitle("Solver Iterations (Jolt vel/pos · Havok iters)")
            .setSingleChoiceItems(SOLVER_LABELS, curSolverPresetIdx, (dlg, which) -> {
                curSolverPresetIdx = which;
                curJoltVel = SOLVER_JOLT_VEL[which];
                curJoltPos = SOLVER_JOLT_POS[which];
                curHavokIters = SOLVER_HAVOK_IT[which];
                NativeBridge.nativeSetSolverIterations(curJoltVel, curJoltPos, curHavokIters);
                updateSolverButtonStyle();
                dlg.dismiss();
            })
            .setNegativeButton("Close", null)
            .show();
    }

    private void applyHudJson(String jsonStr) {
        try {
            JSONObject root = new JSONObject(jsonStr);
            JSONArray engs = root.getJSONArray("engines");

            boolean[] enabled = new boolean[4];
            String[] names = new String[4];
            float[] steps = new float[4];
            float[][] hists = new float[4][];

            int fastIdx = -1, slowIdx = -1, measured = 0;
            double fastMean = 1e30, slowMean = -1.0;

            for (int i = 0; i < Math.min(4, engs.length()); i++) {
                JSONObject e = engs.getJSONObject(i);
                boolean avail = e.getBoolean("available");
                boolean en = e.getBoolean("enabled") && avail;
                double mean = e.getDouble("mean");
                enabled[i] = en;
                names[i] = e.getString("name");
                steps[i] = (float) e.getDouble("step");

                if (en && mean > 0.0) {
                    measured++;
                    if (mean < fastMean) { fastMean = mean; fastIdx = i; }
                    if (mean > slowMean) { slowMean = mean; slowIdx = i; }
                }

                // Update engine toggle chip visual state ONLY when avail/enabled changes
                // (avoids per-poll GradientDrawable allocation + forced requestLayout() hitch)
                int btnState = !avail ? 0 : (en ? 2 : 1);
                if (lastBtnState[i] != btnState) {
                    lastBtnState[i] = btnState;
                    int col = PerfGraphView.ENGINE_COLORS[i];
                    if (btnState == 0) {
                        btnEngines[i].setEnabled(false);
                        btnEngines[i].setAlpha(0.35f);
                        btnEngines[i].setBackground(makeRoundedBg(Color.rgb(20, 26, 38), Color.rgb(60, 70, 85), dp(6)));
                    } else if (btnState == 2) {
                        btnEngines[i].setEnabled(true);
                        btnEngines[i].setAlpha(1.0f);
                        btnEngines[i].setBackground(makeRoundedBg(Color.argb(175, Color.red(col)/2, Color.green(col)/2, Color.blue(col)/2), col, dp(6)));
                    } else {
                        btnEngines[i].setEnabled(true);
                        btnEngines[i].setAlpha(0.65f);
                        btnEngines[i].setBackground(makeRoundedBg(Color.rgb(24, 32, 48), Color.rgb(80, 95, 115), dp(6)));
                    }
                }

                JSONArray hArr = e.getJSONArray("hist");
                float[] hf = new float[hArr.length()];
                for (int k = 0; k < hArr.length(); k++) hf[k] = (float) hArr.getDouble(k);
                hists[i] = hf;
            }

            // Update per-engine summary cards
            for (int i = 0; i < Math.min(4, engs.length()); i++) {
                JSONObject e = engs.getJSONObject(i);
                if (!enabled[i]) {
                    cardViews[i].setVisibility(View.GONE);
                    continue;
                }
                cardViews[i].setVisibility(View.VISIBLE);
                int effT = (i == 3) ? 1 : root.getInt("threads");
                cardTitle[i].setText(String.format(Locale.US, "● %s (%dT)", e.getString("name"), effT));
                if (measured >= 2 && i == fastIdx) {
                    cardBadge[i].setText("FASTEST");
                    cardBadge[i].setTextColor(Color.rgb(52, 245, 175));
                } else if (measured >= 2 && i == slowIdx) {
                    cardBadge[i].setText("SLOWEST");
                    cardBadge[i].setTextColor(Color.rgb(252, 122, 102));
                } else {
                    cardBadge[i].setText(e.getString("sub"));
                    cardBadge[i].setTextColor(Color.rgb(148, 163, 184));
                }
                cardMetrics[i].setText(String.format(Locale.US,
                    "%-7.2f  %-7.2f  %-7.2f  %-7.2f",
                    e.getDouble("step"), e.getDouble("mean"), e.getDouble("p50"), e.getDouble("p95")));
                cardBodies[i].setText(String.format(Locale.US,
                    "Bodies:%d  Sleep:%d  Start:%.1fms",
                    e.getInt("bodies"), e.getInt("sleep"), e.getDouble("start")));
            }

            // Fastest vs Slowest pill banner
            if (measured >= 2 && fastIdx >= 0 && slowIdx >= 0 && fastIdx != slowIdx) {
                double ratio = slowMean / fastMean;
                double pct = (1.0 - fastMean / slowMean) * 100.0;
                String txt = (ratio >= 1.02)
                    ? String.format(Locale.US, "⚡ %s %.2f× faster vs %s (-%.1f%% | %.2f vs %.2fms)",
                        names[fastIdx], ratio, names[slowIdx], pct, fastMean, slowMean)
                    : String.format(Locale.US, "≈ TIE (%s %.2fms vs %s %.2fms)",
                        names[fastIdx], fastMean, names[slowIdx], slowMean);
                txtSpeedupBanner.setText(txt);
                txtSpeedupBanner.setVisibility(View.VISIBLE);
            } else {
                txtSpeedupBanner.setVisibility(View.GONE);
            }

            if (root.getBoolean("blastRecent")) {
                txtBlastStatus.setText(String.format(Locale.US,
                    "💥 BLAST %d%% · %d bodies affected (all active engines)",
                    root.getInt("blastPct"), root.getInt("blastAffected")));
                txtBlastStatus.setVisibility(View.VISIBLE);
            } else {
                txtBlastStatus.setVisibility(View.GONE);
            }

            if (showGraph) {
                graphView.updateData(enabled, names, steps, hists);
            }
        } catch (Exception ignored) {
        }
    }

    private void applyImmersiveMode() {
        View decor = getWindow().getDecorView();
        decor.setSystemUiVisibility(
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            | View.SYSTEM_UI_FLAG_FULLSCREEN
            | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
            | View.SYSTEM_UI_FLAG_LAYOUT_STABLE
            | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
    }

    @Override
    protected void onResume() {
        super.onResume();
        applyImmersiveMode();
        lastHudPostMs = 0L;
        hudUiPending = false;
        if (glView != null) glView.onResume();
    }

    @Override
    protected void onPause() {
        if (glView != null) glView.onPause();
        super.onPause();
    }
}
