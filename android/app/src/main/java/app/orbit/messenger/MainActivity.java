package app.orbit.messenger;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.DownloadManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.text.InputType;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.PermissionRequest;
import android.webkit.URLUtil;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.EditText;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.List;

/** Thin shell: loads the Orbit server in a WebView and wires up files, camera, microphone and downloads. */
public class MainActivity extends Activity {
    private static final String PREFS = "orbit";
    private static final String KEY_SERVER = "server";
    private static final int REQ_FILE = 1;
    private static final int REQ_PERMS = 2;

    private WebView web;
    private String server;
    private ValueCallback<Uri[]> fileCallback;
    private PermissionRequest pendingRequest;
    private AlertDialog dialog;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        web = new WebView(this);
        web.setLayoutParams(new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(web);
        configure(web);
        server = getSharedPreferences(PREFS, MODE_PRIVATE).getString(KEY_SERVER, null);
        if (state != null) {
            web.restoreState(state);
        } else if (server == null) {
            askServer(null);
        } else {
            web.loadUrl(server);
        }
    }

    private void configure(WebView view) {
        WebSettings s = view.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        CookieManager.getInstance().setAcceptCookie(true);
        view.addJavascriptInterface(new Bridge(), "OrbitApp");
        view.setDownloadListener((url, agent, disposition, mime, length) -> download(url, agent, disposition, mime));
        view.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (isServer(uri)) return false;
                try {
                    startActivity(new Intent(Intent.ACTION_VIEW, uri));
                } catch (RuntimeException e) {
                    Toast.makeText(MainActivity.this, "Нет приложения для " + uri, Toast.LENGTH_LONG).show();
                }
                return true;
            }

            @Override
            public void onReceivedError(WebView v, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame()) {
                    askServer("Не удалось открыть " + server + "\n" + error.getDescription());
                }
            }

            @Override
            public void onPageStarted(WebView v, String url, Bitmap icon) {
                super.onPageStarted(v, url, icon);
            }
        });
        view.setWebChromeClient(new WebChromeClient() {
            @Override
            public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> callback, FileChooserParams params) {
                if (fileCallback != null) fileCallback.onReceiveValue(null);
                fileCallback = callback;
                try {
                    startActivityForResult(params.createIntent(), REQ_FILE);
                } catch (RuntimeException e) {
                    fileCallback = null;
                    callback.onReceiveValue(null);
                    return false;
                }
                return true;
            }

            @Override
            public void onPermissionRequest(PermissionRequest request) {
                runOnUiThread(() -> handlePermission(request));
            }
        });
    }

    private boolean isServer(Uri uri) {
        Uri base = server == null ? null : Uri.parse(server);
        return base != null && base.getScheme() != null && base.getScheme().equals(uri.getScheme())
                && base.getHost() != null && base.getHost().equalsIgnoreCase(uri.getHost())
                && base.getPort() == uri.getPort();
    }

    /** Page permission requests are only honoured for the configured server, after the Android prompt. */
    private void handlePermission(PermissionRequest request) {
        if (!isServer(request.getOrigin())) {
            request.deny();
            return;
        }
        List<String> needed = new ArrayList<>();
        for (String resource : request.getResources()) {
            String perm = null;
            if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(resource)) perm = Manifest.permission.RECORD_AUDIO;
            if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(resource)) perm = Manifest.permission.CAMERA;
            if (perm != null && checkSelfPermission(perm) != PackageManager.PERMISSION_GRANTED) needed.add(perm);
        }
        if (needed.isEmpty()) {
            request.grant(request.getResources());
            return;
        }
        if (pendingRequest != null) pendingRequest.deny();
        pendingRequest = request;
        requestPermissions(needed.toArray(new String[0]), REQ_PERMS);
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] results) {
        if (code != REQ_PERMS || pendingRequest == null) return;
        PermissionRequest request = pendingRequest;
        pendingRequest = null;
        List<String> allowed = new ArrayList<>();
        for (String resource : request.getResources()) {
            String perm = PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(resource) ? Manifest.permission.RECORD_AUDIO
                    : PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(resource) ? Manifest.permission.CAMERA : null;
            if (perm != null && checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED) allowed.add(resource);
        }
        if (allowed.isEmpty()) request.deny();
        else request.grant(allowed.toArray(new String[0]));
    }

    @Override
    protected void onActivityResult(int code, int result, Intent data) {
        if (code != REQ_FILE || fileCallback == null) {
            super.onActivityResult(code, result, data);
            return;
        }
        fileCallback.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(result, data));
        fileCallback = null;
    }

    private void download(String url, String agent, String disposition, String mime) {
        try {
            DownloadManager.Request request = new DownloadManager.Request(Uri.parse(url));
            request.addRequestHeader("Cookie", CookieManager.getInstance().getCookie(url));
            request.addRequestHeader("User-Agent", agent);
            request.setMimeType(mime);
            request.setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED);
            request.setDestinationInExternalPublicDir(android.os.Environment.DIRECTORY_DOWNLOADS,
                    URLUtil.guessFileName(url, disposition, mime));
            ((DownloadManager) getSystemService(Context.DOWNLOAD_SERVICE)).enqueue(request);
            Toast.makeText(this, "Загрузка начата", Toast.LENGTH_SHORT).show();
        } catch (RuntimeException e) {
            Toast.makeText(this, "Не удалось скачать: " + e.getMessage(), Toast.LENGTH_LONG).show();
        }
    }

    /** Normalises what the user typed; returns null when it is not a usable http(s) address. */
    static String normalize(String text) {
        String value = text.trim();
        if (value.isEmpty()) return null;
        if (!value.contains("://")) value = "http://" + value;
        Uri uri = Uri.parse(value);
        String scheme = uri.getScheme();
        if (uri.getHost() == null || scheme == null || !(scheme.equals("http") || scheme.equals("https"))) return null;
        return uri.buildUpon().path("/").clearQuery().fragment(null).build().toString();
    }

    private void askServer(String problem) {
        if (dialog != null && dialog.isShowing()) dialog.dismiss();
        EditText input = new EditText(this);
        input.setInputType(InputType.TYPE_TEXT_VARIATION_URI);
        input.setHint("192.168.1.5:8080");
        input.setSingleLine();
        if (server != null) input.setText(server);
        String hint = "Адрес сервера Orbit (например 192.168.1.5:8080 или https://chat.example.com). "
                + "На эмуляторе компьютер доступен как 10.0.2.2:8080.";
        dialog = new AlertDialog.Builder(this)
                .setTitle("Сервер Orbit")
                .setMessage(problem == null ? hint : problem + "\n\n" + hint)
                .setView(input)
                .setCancelable(server != null)
                .setPositiveButton("Подключиться", (d, w) -> {
                    String address = normalize(input.getText().toString());
                    if (address == null) {
                        askServer("Адрес выглядит неверно.");
                        return;
                    }
                    if (!address.equals(server)) CookieManager.getInstance().removeAllCookies(null);
                    server = address;
                    getSharedPreferences(PREFS, MODE_PRIVATE).edit().putString(KEY_SERVER, address).apply();
                    web.loadUrl(address);
                })
                .setNeutralButton(server == null ? null : "Повторить", (d, w) -> web.loadUrl(server))
                .create();
        dialog.show();
    }

    /** Exposed to the page so the web menu can offer "server address". */
    private class Bridge {
        @JavascriptInterface
        public void changeServer() {
            runOnUiThread(() -> askServer(null));
        }
    }

    @Override
    public void onBackPressed() {
        if (web.canGoBack()) web.goBack();
        else super.onBackPressed();
    }

    @Override
    protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        web.saveState(state);
    }

    @Override
    protected void onResume() {
        super.onResume();
        web.onResume();
    }

    @Override
    protected void onPause() {
        CookieManager.getInstance().flush();
        web.onPause();
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        if (dialog != null) dialog.dismiss();
        if (fileCallback != null) fileCallback.onReceiveValue(null);
        web.destroy();
        super.onDestroy();
    }
}
