package in.cassettedrop.launcher;

import android.app.Activity;
import android.os.Bundle;
import android.content.Intent;
import android.content.ActivityNotFoundException;
import android.net.Uri;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.ScrollView;

public class MainActivity extends Activity {
    private int dp(float n) {
        return Math.round(n * getResources().getDisplayMetrics().density);
    }
    private TextView text(String val, int sp, int col, boolean bold) {
        TextView t = new TextView(this);
        t.setText(val);
        t.setTextSize(sp);
        t.setTextColor(col);
        t.setGravity(Gravity.CENTER);
        t.setLineSpacing(dp(3), 1f);
        if (bold) t.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
        return t;
    }
    private void gap(LinearLayout layout, int size) {
        View v = new View(this);
        layout.addView(v, new LinearLayout.LayoutParams(1, dp(size)));
    }
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().setStatusBarColor(Color.rgb(8,18,32));
        getWindow().setNavigationBarColor(Color.rgb(8,18,32));
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setBackgroundColor(Color.rgb(8,18,32));
        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setGravity(Gravity.CENTER);
        content.setPadding(dp(28),dp(48),dp(28),dp(52));
        scroll.addView(content, new ScrollView.LayoutParams(-1,-1));
        ImageView icon = new ImageView(this);
        icon.setImageResource(in.cassettedrop.launcher.R.drawable.cassette_icon);
        icon.setContentDescription("CassetteDrop icon");
        content.addView(icon, new LinearLayout.LayoutParams(dp(132),dp(132)));
        gap(content,24);
        content.addView(text("CassetteDrop",34,Color.WHITE,true));
        gap(content,13);
        content.addView(text("Drop files. Not boundaries.",17,Color.rgb(126,225,226),true));
        gap(content,20);
        content.addView(text("Open the encrypted peer-to-peer transfer web app in your browser. Pair both devices, select a file and accept the transfer.",16,Color.rgb(182,201,223),false));
        gap(content,30);
        Button open = new Button(this);
        open.setText("Open CassetteDrop");
        open.setTextSize(18);
        open.setAllCaps(false);
        open.setTextColor(Color.rgb(8,18,32));
        GradientDrawable shape = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT,new int[]{Color.rgb(87,228,228),Color.rgb(168,143,255)});
        shape.setCornerRadius(dp(24));
        open.setBackground(shape);
        content.addView(open,new LinearLayout.LayoutParams(-1,dp(56)));
        TextView status=text("",14,Color.rgb(254,174,172),false);
        gap(content,12);content.addView(status);
        open.setOnClickListener(v -> {
            try {
                startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse("https://cassettedrop.bsgautam.chatgpt.site")));
            } catch (ActivityNotFoundException e) {
                status.setText("No browser detected. Install a browser first.");
            }
        });
        gap(content,25);
        content.addView(text("Companion launcher • Transfers run in your browser.\nFor a standalone home-screen app, open CassetteDrop in Chrome and select Install app or Add to Home screen.",14,Color.rgb(143,159,181),false));
        setContentView(scroll);
    }
}
