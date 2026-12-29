package in.cassettedrop.launcher;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import androidx.browser.customtabs.CustomTabsCallback;
import androidx.browser.customtabs.CustomTabsClient;
import androidx.browser.customtabs.CustomTabsService;
import androidx.browser.customtabs.CustomTabsServiceConnection;
import androidx.browser.customtabs.CustomTabsSession;
import androidx.browser.trusted.TrustedWebActivityIntent;
import androidx.browser.trusted.TrustedWebActivityIntentBuilder;

/** Opens only our verified first-party origin using a Chrome Trusted Web Activity.
 *  No launch of a regular browser or arbitrary input URI on validation failure. */
public final class MainActivity extends Activity {
    private static final String HOST = "cassettedrop.vercel.app";
    private static final Uri ORIGIN = Uri.parse("https://" + HOST);
    private static final Uri APP = Uri.parse("https://" + HOST + "/app/");
    private static final String[] PROVIDERS = {"com.android.chrome","com.chrome.beta","com.chrome.dev","com.chrome.canary"};
    private static final long VALIDATION_TIMEOUT_MS = 20000L;
    private final Handler main = new Handler(Looper.getMainLooper());
    private CustomTabsServiceConnection connection;
    private CustomTabsSession session;
    private Runnable timeout;
    private boolean bound, launched;
    private int attempt;
    private Button retry;
    private TextView status;
    private Uri target = APP;

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().setStatusBarColor(Color.rgb(10, 15, 25));
        getWindow().setNavigationBarColor(Color.rgb(10, 15, 25));
        buildScreen();
        Uri parsed = allowedTarget(getIntent());
        if (parsed == null) {
            showFailure("This pairing link is invalid. Open CassetteDrop normally and scan the code from inside the app.");
            retry.setText("Open CassetteDrop");
            return;
        }
        target = parsed;
        beginVerification();
    }

    /** Only the app route, no query, with a manual pair fragment containing a base64url token.
     *  Untrusted caller inputs never control the TWA origin or path. */
    private static Uri allowedTarget(Intent intent) {
        if (intent == null || !Intent.ACTION_VIEW.equals(intent.getAction()) || intent.getData() == null) return APP;
        Uri u = intent.getData();
        if (!"https".equals(u.getScheme()) || !HOST.equals(u.getEncodedAuthority()) ||
            !("/app/".equals(u.getPath()) || "/app".equals(u.getPath())) || u.getEncodedQuery()!=null) return null;
        String fragment=u.getFragment();
        if(fragment==null || fragment.isEmpty())return APP;
        if(fragment.length()>200016 || !fragment.matches("(?:pair|cdq)=[A-Za-z0-9_-]+"))return null;
        return Uri.parse(APP.toString()+"#"+fragment);
    }

    private void buildScreen() {
        ScrollView scroll=new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setBackgroundColor(Color.rgb(10,15,25));
        LinearLayout panel=new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setGravity(Gravity.CENTER);
        int pad=dp(30);panel.setPadding(pad,pad,pad,pad);
        ImageView icon=new ImageView(this);icon.setImageResource(R.drawable.cassette_icon);
        LinearLayout.LayoutParams ico=new LinearLayout.LayoutParams(dp(82),dp(82));ico.bottomMargin=dp(20);
        panel.addView(icon,ico);
        TextView title=new TextView(this);title.setText("CassetteDrop");title.setTextSize(32);
        title.setGravity(Gravity.CENTER);title.setTextColor(Color.WHITE);
        panel.addView(title,new LinearLayout.LayoutParams(-1,-2));
        TextView subtitle=new TextView(this);subtitle.setText("PRIVATE • DIRECT • SECURE");
        subtitle.setTextColor(Color.rgb(102,220,195));subtitle.setTextSize(11);subtitle.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams sub=new LinearLayout.LayoutParams(-1,-2);sub.topMargin=dp(9);sub.bottomMargin=dp(24);panel.addView(subtitle,sub);
        status=new TextView(this);status.setTextSize(15);status.setTextColor(Color.rgb(226,234,245));status.setGravity(Gravity.CENTER);
        status.setLineSpacing(dp(3),1);status.setText("Preparing secure standalone session…");panel.addView(status,new LinearLayout.LayoutParams(-1,-2));
        retry=new Button(this);retry.setText("Retry verification");retry.setTextColor(Color.rgb(12,25,25));
        retry.setBackgroundTintList(android.content.res.ColorStateList.valueOf(Color.rgb(102,220,195)));
        LinearLayout.LayoutParams rb=new LinearLayout.LayoutParams(-1,dp(52));rb.topMargin=dp(24);
        panel.addView(retry,rb);retry.setVisibility(View.GONE);retry.setOnClickListener(v -> beginVerification());
        scroll.addView(panel,new ScrollView.LayoutParams(-1,-1));setContentView(scroll);
    }
    private int dp(int x){return Math.round(x*getResources().getDisplayMetrics().density);}

    private String supportedProvider() {
        PackageManager pm=getPackageManager();
        for(String pkg:PROVIDERS){
            try {
                PackageInfo info=pm.getPackageInfo(pkg,0);
                int major=Integer.parseInt(info.versionName.split("\\.")[0]);
                if(major<72)continue;
                Intent probe=new Intent(CustomTabsService.ACTION_CUSTOM_TABS_CONNECTION).setPackage(pkg);
                if(pm.resolveService(probe,0)!=null)return pkg;
            } catch(Exception ignored) {}
        }
        return null;
    }
    private void beginVerification() {
        stopConnection();
        launched=false;
        final int id=++attempt;
        retry.setVisibility(View.GONE);
        status.setText("Verifying CassetteDrop’s secure app domain…");
        String provider=supportedProvider();
        if(provider==null){
            showFailure("A compatible, enabled Chrome browser (version 72 or newer) is required as the Trusted Web Activity engine. Install or update Chrome, then retry. CassetteDrop will not open an ordinary browser tab.");
            return;
        }
        connection=new CustomTabsServiceConnection(){
            @Override public void onCustomTabsServiceConnected(ComponentName component,CustomTabsClient client){
                if(id!=attempt || launched || isFinishing())return;
                try{
                    client.warmup(0);
                    session=client.newSession(new CustomTabsCallback(){
                        @Override public void onRelationshipValidationResult(int relation,Uri requestedOrigin,boolean result,Bundle extras){
                            main.post(()->{
                                if(id!=attempt || launched || isFinishing())return;
                                if(relation!=CustomTabsService.RELATION_HANDLE_ALL_URLS || requestedOrigin==null ||
                                   !ORIGIN.equals(requestedOrigin))return;
                                if(!result){showFailure("The app’s secure domain relationship could not be verified. Check your internet connection, wait for the website’s Android verification to finish, then retry. An ordinary browser will not be launched.");return;}
                                openTrusted(id);
                            });
                        }
                    });
                    if(session==null || !session.validateRelationship(CustomTabsService.RELATION_HANDLE_ALL_URLS,ORIGIN,null)){
                        showFailure("This Chrome provider could not start secure domain verification. Update Chrome and retry. An ordinary browser will not be launched.");
                    }
                } catch(RuntimeException err){showFailure("Could not prepare a verified standalone session. Update Chrome or reconnect to the internet, then retry.");}
            }
            @Override public void onServiceDisconnected(ComponentName name){
                if(id==attempt&&!launched&&!isFinishing())showFailure("Chrome’s secure session disconnected. Retry when Chrome is available.");
            }
        };
        try{
            bound=CustomTabsClient.bindCustomTabsService(this,provider,connection);
            if(!bound){showFailure("Unable to connect to a compatible Chrome Trusted Web Activity provider. Update Chrome and retry.");return;}
            timeout=()->{if(id==attempt&&!launched&&!isFinishing())showFailure("Secure domain verification timed out. Check internet access and retry. No ordinary browser was opened.");};
            main.postDelayed(timeout,VALIDATION_TIMEOUT_MS);
        } catch(RuntimeException err){showFailure("The required Trusted Web Activity provider could not be started. Check Chrome and retry.");}
    }

    private void openTrusted(int id){
        if(id!=attempt || session==null||launched||isFinishing())return;
        try{
            launched=true;
            status.setText("Opening verified standalone CassetteDrop…");
            TrustedWebActivityIntent trusted=new TrustedWebActivityIntentBuilder(target).build(session);
            trusted.launchTrustedWebActivity(this);
            finish();
        } catch(RuntimeException err){
            launched=false;
            showFailure("The verified standalone activity could not be opened. Update Chrome and retry. No ordinary browser was opened.");
        }
    }
    private void showFailure(String message){
        stopConnection();
        status.setText(message);
        retry.setText("Retry verification");retry.setVisibility(View.VISIBLE);
    }
    private void stopConnection(){
        attempt++;
        if(timeout!=null){main.removeCallbacks(timeout);timeout=null;}
        if(connection!=null&&bound){try{unbindService(connection);}catch(IllegalArgumentException ignored){}}
        bound=false;connection=null;session=null;
    }
    @Override protected void onDestroy(){stopConnection();super.onDestroy();}
}

