#!/usr/bin/env bash
set -e
mkdir -p "$(dirname 'settings.gradle.kts')"
cat > 'settings.gradle.kts' <<'SVET_EOF'
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositories { google(); mavenCentral() }
}
rootProject.name = "SvetPoScenariyu"
include(":app")
SVET_EOF
mkdir -p "$(dirname 'build.gradle.kts')"
cat > 'build.gradle.kts' <<'SVET_EOF'
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
SVET_EOF
mkdir -p "$(dirname 'gradle.properties')"
cat > 'gradle.properties' <<'SVET_EOF'
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
android.useAndroidX=false
SVET_EOF
mkdir -p "$(dirname 'app/build.gradle.kts')"
cat > 'app/build.gradle.kts' <<'SVET_EOF'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "com.svet.scenariy"
    compileSdk = 34
    defaultConfig {
        applicationId = "com.svet.scenariy"
        minSdk = 24
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    signingConfigs {
        create("svet") {
            storeFile = file("svet.p12")
            storePassword = "svetsvet"
            keyAlias = "svet"
            keyPassword = "svetsvet"
            storeType = "pkcs12"
        }
    }
    buildTypes {
        getByName("debug") { signingConfig = signingConfigs.getByName("svet") }
    }
}
SVET_EOF
mkdir -p "$(dirname 'app/src/main/AndroidManifest.xml')"
cat > 'app/src/main/AndroidManifest.xml' <<'SVET_EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <application
        android:label="Свет по сценарию"
        android:theme="@android:style/Theme.DeviceDefault.NoActionBar">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:configChanges="orientation|screenSize|keyboardHidden">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
SVET_EOF
mkdir -p "$(dirname 'app/src/main/java/com/svet/scenariy/MainActivity.kt')"
cat > 'app/src/main/java/com/svet/scenariy/MainActivity.kt' <<'SVET_EOF'
package com.svet.scenariy

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebView
import java.util.UUID

@SuppressLint("MissingPermission", "SetJavaScriptEnabled")
@Suppress("DEPRECATION")
class MainActivity : Activity() {
    private lateinit var web: WebView
    private var fileCb: ValueCallback<Array<Uri>>? = null
    private var gatt: BluetoothGatt? = null
    private var chr: BluetoothGattCharacteristic? = null
    private var current: String? = null
    private var scanner: BluetoothLeScanner? = null
    private var scanning = false
    private var pending: (() -> Unit)? = null
    private var lastPush = 0L
    private var saveText: String? = null
    private val found = LinkedHashMap<String, Pair<String, Int>>()
    private val ui = Handler(Looper.getMainLooper())
    private val prefs by lazy { getSharedPreferences("svet", MODE_PRIVATE) }
    private val svcId = UUID.fromString("0000fff0-0000-1000-8000-00805f9b34fb")
    private val chrId = UUID.fromString("0000fff3-0000-1000-8000-00805f9b34fb")
    private val stopper = Runnable { stopScan(true) }
    private val connWatch = Runnable {
        if (chr == null) {
            drop()
            note("err", "Не удалось подключиться. Подойди ближе и попробуй ещё раз.")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        web = WebView(this)
        setContentView(web)
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.settings.mediaPlaybackRequiresUserGesture = false
        web.addJavascriptInterface(Bridge(), "Ble")
        web.webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(
                w: WebView,
                cb: ValueCallback<Array<Uri>>,
                params: FileChooserParams
            ): Boolean {
                fileCb?.onReceiveValue(null)
                fileCb = cb
                return try {
                    startActivityForResult(params.createIntent(), 1)
                    true
                } catch (e: Exception) {
                    fileCb = null
                    false
                }
            }
        }
        web.loadUrl("file:///android_asset/index.html")
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 1) {
            fileCb?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(resultCode, data))
            fileCb = null
        }
        if (requestCode == 2) {
            val uri = data?.data
            val t = saveText
            saveText = null
            if (resultCode == RESULT_OK && uri != null && t != null) {
                try {
                    contentResolver.openOutputStream(uri)?.use { it.write(t.toByteArray(Charsets.UTF_8)) }
                    note("info", "Сценарий сохранён.")
                } catch (e: Exception) {
                    note("err", "Не удалось сохранить файл.")
                }
            }
        }
    }

    private fun note(state: String, msg: String) {
        ui.post { web.evaluateJavascript("window.onBle&&window.onBle('$state','$msg')", null) }
    }

    private fun needed(): Array<String> =
        if (Build.VERSION.SDK_INT >= 31)
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun withPerms(action: () -> Unit) {
        val missing = needed().filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isNotEmpty()) {
            pending = action
            requestPermissions(missing.toTypedArray(), 7)
            return
        }
        action()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode == 7) {
            val p = pending
            pending = null
            if (grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }) p?.invoke()
            else note("err", "Нужно разрешение на Bluetooth.")
        }
    }

    private fun adapter(): BluetoothAdapter? {
        val ad = (getSystemService(BLUETOOTH_SERVICE) as BluetoothManager).adapter
        if (ad == null || !ad.isEnabled) {
            note("err", "Включи Bluetooth и попробуй ещё раз.")
            return null
        }
        return ad
    }

    private fun drop() {
        val g = gatt
        gatt = null
        chr = null
        ui.removeCallbacks(connWatch)
        try {
            g?.disconnect()
            g?.close()
        } catch (e: Exception) {
        }
    }

    private fun connectTo(mac: String) {
        withPerms {
            val ad = adapter() ?: return@withPerms
            drop()
            current = mac
            gatt = ad.getRemoteDevice(mac).connectGatt(this, false, gattCb, BluetoothDevice.TRANSPORT_LE)
            ui.postDelayed(connWatch, 10000)
        }
    }

    private fun startScan() {
        withPerms {
            val ad = adapter() ?: return@withPerms
            stopScan(false)
            found.clear()
            scanner = ad.bluetoothLeScanner
            scanning = true
            scanner?.startScan(scanCb)
            ui.postDelayed(stopper, 12000)
        }
    }

    private fun stopScan(final: Boolean) {
        ui.removeCallbacks(stopper)
        if (scanning) {
            scanning = false
            try {
                scanner?.stopScan(scanCb)
            } catch (e: Exception) {
            }
            if (final) push(true)
        }
    }

    private fun push(force: Boolean) {
        val now = System.currentTimeMillis()
        if (!force && now - lastPush < 700) return
        lastPush = now
        val json = found.entries.joinToString(",", "[", "]") {
            "{\"name\":\"" + it.value.first.replace("\"", "").replace("\\", "") +
                "\",\"mac\":\"" + it.key + "\",\"rssi\":" + it.value.second + "}"
        }
        ui.post { web.evaluateJavascript("window.onScan&&window.onScan($json)", null) }
    }

    private val scanCb = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val name = result.device.name ?: return
            if (!(name.startsWith("ELK") || name.startsWith("LEDBLE"))) return
            val mac = result.device.address
            val isNew = !found.containsKey(mac)
            found[mac] = Pair(name, result.rssi)
            push(isNew)
        }
    }

    private val gattCb = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            if (g !== gatt) return
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                g.discoverServices()
            } else {
                drop()
                note("off", "Лента отключилась. Нажми «Подключить ленту».")
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            if (g !== gatt) return
            val c = g.getService(svcId)?.getCharacteristic(chrId)
            if (c == null) {
                note("err", "У ленты не найден канал FFF3.")
                return
            }
            chr = c
            ui.removeCallbacks(connWatch)
            note("ok", "")
        }
    }

    override fun onDestroy() {
        drop()
        super.onDestroy()
    }

    inner class Bridge {
        @JavascriptInterface
        fun hasSaved(): Boolean = prefs.getString("mac", null) != null

        @JavascriptInterface
        fun connect() {
            ui.post {
                val mac = prefs.getString("mac", null)
                if (mac == null) note("err", "Лента ещё не выбрана.") else connectTo(mac)
            }
        }

        @JavascriptInterface
        fun scan() {
            ui.post { startScan() }
        }

        @JavascriptInterface
        fun cancel() {
            ui.post { stopScan(false) }
        }

        @JavascriptInterface
        fun pick(mac: String) {
            ui.post {
                stopScan(false)
                connectTo(mac)
            }
        }

        @JavascriptInterface
        fun keep() {
            current?.let { prefs.edit().putString("mac", it).apply() }
        }

        @JavascriptInterface
        fun forget() {
            ui.post {
                prefs.edit().remove("mac").apply()
                stopScan(false)
                drop()
            }
        }

        @JavascriptInterface
        fun save(name: String, text: String) {
            ui.post {
                saveText = text
                val i = Intent(Intent.ACTION_CREATE_DOCUMENT)
                i.addCategory(Intent.CATEGORY_OPENABLE)
                i.type = "application/json"
                i.putExtra(Intent.EXTRA_TITLE, name)
                try {
                    startActivityForResult(i, 2)
                } catch (e: Exception) {
                    note("err", "Не удалось открыть окно сохранения.")
                }
            }
        }

        @JavascriptInterface
        fun disconnect() {
            ui.post { drop() }
        }

        @JavascriptInterface
        fun send(r: Int, g: Int, b: Int) {
            val c = chr ?: return
            val gt = gatt ?: return
            c.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
            c.value = byteArrayOf(0x7e, 7, 5, 3, r.toByte(), g.toByte(), b.toByte(), 0x10, 0xef.toByte())
            gt.writeCharacteristic(c)
        }
    }
}
SVET_EOF
mkdir -p "$(dirname 'app/src/main/assets/index.html')"
cat > 'app/src/main/assets/index.html' <<'SVET_EOF'
<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Свет по сценарию</title>
<style>
:root{--bg:#f3f4f7;--card:#fff;--ink:#14161b;--mute:#5d6577;--line:#dcdfe7;--accent:#14161b;--onaccent:#fff;box-sizing:border-box;padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px)}
@media (prefers-color-scheme: dark){:root:not([data-theme="light"]){--bg:#0f1115;--card:#181b22;--ink:#eef0f4;--mute:#8d94a3;--line:#2a2f3a;--accent:#eef0f4;--onaccent:#0f1115}}
:root[data-theme="dark"]{--bg:#0f1115;--card:#181b22;--ink:#eef0f4;--mute:#8d94a3;--line:#2a2f3a;--accent:#eef0f4;--onaccent:#0f1115}
html{scroll-padding-top:env(safe-area-inset-top,0px)}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:560px;margin:0 auto;padding:16px 16px 48px}
h1{font-size:26px;margin:4px 0 12px;letter-spacing:-.01em}
#glow{height:70px;border-radius:18px;background:#000;border:1px solid var(--line)}
.row{display:flex;gap:8px;margin:10px 0;flex-wrap:wrap}
button{flex:1 1 0;min-width:96px;font:inherit;font-weight:600;padding:11px 10px;border-radius:12px;border:1px solid var(--line);background:var(--card);color:var(--ink);cursor:pointer;touch-action:manipulation}
button:focus-visible,input:focus-visible,summary:focus-visible{outline:3px solid #3d6bff;outline-offset:2px}
button.on{background:var(--accent);color:var(--onaccent);border-color:var(--accent)}
#status{min-height:2.6em;margin:4px 0;color:var(--mute);font-size:14px}
#wave{border:1px solid var(--line);border-radius:14px;overflow:hidden;background:var(--card)}
canvas{display:block;touch-action:none}
audio{width:100%;margin:10px 0 2px}
#tap{display:none;width:100%;height:120px;font-size:30px;background:var(--accent);color:var(--onaccent);border-radius:18px;margin:6px 0}
.card{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:12px 14px;margin:10px 0}
.card b{display:block;margin-bottom:6px}
.sw{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
.sw button{flex:0 0 36px;min-width:36px;height:36px;padding:0;border-radius:50%}
.sw button.on{outline:3px solid var(--ink);outline-offset:2px}
input[type=color]{width:44px;height:36px;border:1px solid var(--line);border-radius:8px;padding:0;background:none}
label{display:flex;align-items:center;gap:10px;color:var(--mute);font-size:14px;margin-top:8px}
input[type=range]{flex:1;accent-color:var(--ink)}
summary{cursor:pointer;font-weight:600}
</style>
</head>
<body>
<main>
<h1>Свет по сценарию</h1>
<div id="glow"></div>
<div class="row"><button id="bt">Подключить ленту</button><button id="other" style="display:none">Другая лента</button><button id="pick">Выбрать трек</button><input id="fi" type="file" accept="audio/*" hidden></div>
<div id="status" role="status" aria-live="polite">Закрой wl.smartled, подключи ленту и выбери трек.</div>
<div id="wave"><canvas id="cv"></canvas></div>
<audio id="au" controls preload="auto"></audio>
<div class="row"><button id="zo">Масштаб −</button><button id="zi">Масштаб +</button><button id="mPt">Точки</button><button id="mRec">Запись</button></div>
<button id="tap">ТАП</button>
<div class="card"><b>Цвет и эффект новой точки</b>
 <div class="sw" id="sw"><input type="color" id="col" aria-label="Свой цвет"></div>
 <div class="row" id="seg"><button data-k="flash">Вспышка</button><button data-k="fade">Переход</button><button data-k="off">Выкл</button></div>
 <label>Длина <input id="len" type="range" min="0.05" max="2" step="0.05"><span id="lenv"></span></label>
 <label><input type="checkbox" id="cyc"> В записи менять цвет по кругу</label>
</div>
<div class="card"><b>Выбранная точка: <span id="seltxt">нет</span></b>
 <div class="row"><button id="nl">−0,05 с</button><button id="nr">+0,05 с</button><button id="test">Тест цвета</button><button id="del">Удалить</button></div>
</div>
<details class="card"><summary>Тонкая настройка</summary>
 <label>Опережение ленты <input id="lead" type="range" min="0" max="400" step="10" value="100"><span id="leadv"></span></label>
 <label>Поправка тапа <input id="adj" type="range" min="0" max="200" step="10" value="50"><span id="adjv"></span></label>
</details>
<div class="row"><button id="undo">Отменить последнюю</button><button id="clr">Очистить всё</button><button id="exp">Сохранить файлом</button><button id="imp">Загрузить сценарий</button><input id="ji" type="file" accept=".json,application/json" hidden></div>
</main>
<div id="pk" style="display:none;position:fixed;inset:0;background:rgba(0,0,0,.6);z-index:9;align-items:flex-end">
 <div class="card" style="width:100%;margin:0;border-radius:20px 20px 0 0;max-height:80vh;overflow:auto;padding-bottom:24px">
  <b>Выбери свою ленту</b>
  <div style="color:var(--mute);font-size:14px">Подойди к ленте поближе: нужная будет выше всех, с самым сильным сигналом. Нажми на строку, и лента мигнёт белым.</div>
  <div id="pl"></div>
  <div id="pc" style="display:none"><p>Лента мигает белым. Это твоя?</p><div class="row"><button id="pyes">Это моя</button><button id="pno">Не моя</button></div></div>
  <button id="pcl">Закрыть</button>
 </div>
</div>
<script>
const $=s=>document.querySelector(s),hex=h=>[1,3,5].map(i=>parseInt(h.slice(i,i+2),16)),au=$('#au');
const PAL=['#ff2d3d','#ff9d00','#2bd96b','#18c8ff','#3d6bff','#d43dff','#ffffff'],PK=100;
let P=[],nid=0,sel=0,B={c:PAL[0],k:'flash',len:.3},mode='pt',pk=null,dur=0,pps=60,vs=0,hold=0,fkey='',cy=0,lead=100,tapAdj=50,testC=[0,0,0],testUntil=0,chr=null,busy=false,lastSent='',fname='сценарий';
const status=t=>{$('#status').textContent=t};
const fmt=s=>{s=Math.max(0,s);return Math.floor(s/60)+':'+String(Math.floor(s%60)).padStart(2,'0')};
const selP=()=>P.find(p=>p.id===sel);
const sortP=()=>P.sort((a,b)=>a.t-b.t);
function store(){try{if(fkey)localStorage.setItem(fkey,JSON.stringify(P))}catch(e){}}

// панель кисти
PAL.forEach(c=>{const b=document.createElement('button');b.style.background=c;b.dataset.c=c;b.setAttribute('aria-label','Цвет '+c);b.onclick=()=>apply('c',c);$('#sw').insertBefore(b,$('#col'))});
function syncUI(){
 document.querySelectorAll('#sw button').forEach(b=>b.classList.toggle('on',b.dataset.c===B.c));
 $('#col').value=B.c;
 document.querySelectorAll('#seg button').forEach(b=>b.classList.toggle('on',b.dataset.k===B.k));
 $('#len').value=B.len;$('#lenv').textContent=B.len.toFixed(2)+' с';
 const p=selP();$('#seltxt').textContent=p?p.t.toFixed(2)+' с':'нет';
}
function apply(k,v){B[k]=v;const p=selP();if(p){p[k]=v;store()}syncUI()}
$('#col').oninput=e=>apply('c',e.target.value);
$('#len').oninput=e=>apply('len',+e.target.value);
document.querySelectorAll('#seg button').forEach(b=>b.onclick=()=>apply('k',b.dataset.k));
function setSel(id){sel=id;const p=selP();if(p)B={c:p.c,k:p.k,len:p.len};syncUI()}
$('#lead').oninput=e=>{lead=+e.target.value;$('#leadv').textContent=lead+' мс'};$('#lead').oninput({target:$('#lead')});
$('#adj').oninput=e=>{tapAdj=+e.target.value;$('#adjv').textContent=tapAdj+' мс'};$('#adj').oninput({target:$('#adj')});

// режимы и масштаб
function setMode(m){mode=m;$('#mPt').classList.toggle('on',m==='pt');$('#mRec').classList.toggle('on',m==='rec');$('#tap').style.display=m==='rec'?'block':'none'}
$('#mPt').onclick=()=>setMode('pt');$('#mRec').onclick=()=>setMode('rec');setMode('pt');
$('#zi').onclick=()=>{pps=Math.min(400,pps*1.5)};$('#zo').onclick=()=>{pps=Math.max(10,pps/1.5)};

// точки
function addPoint(t,c){const p={id:++nid,t:Math.max(0,+t.toFixed(3)),c:c||B.c,k:B.k,len:B.len};P.push(p);sortP();store();return p}
$('#tap').onpointerdown=e=>{e.preventDefault();if(!au.src){status('Сначала выбери трек.');return}addPoint(au.currentTime-tapAdj/1000,$('#cyc').checked?PAL[cy++%PAL.length]:B.c);syncUI()};
$('#nl').onclick=()=>{const p=selP();if(p){p.t=Math.max(0,p.t-.05);sortP();store();syncUI()}};
$('#nr').onclick=()=>{const p=selP();if(p){p.t+=.05;sortP();store();syncUI()}};
$('#del').onclick=()=>{P=P.filter(p=>p.id!==sel);sel=0;store();syncUI()};
$('#test').onclick=()=>{testC=hex(B.c);testUntil=performance.now()+700};
$('#undo').onclick=()=>{if(!P.length)return;const m=Math.max(...P.map(p=>p.id));P=P.filter(p=>p.id!==m);if(sel===m)sel=0;store();syncUI()};
$('#clr').onclick=()=>{if(P.length&&confirm('Удалить все точки?')){P=[];sel=0;store();syncUI()}};
$('#exp').onclick=()=>{const data=JSON.stringify({name:fname,points:P}),nm=fname.replace(/\.[^.]+$/,'')+'.svet.json';if(window.Ble&&window.Ble.save){window.Ble.save(nm,data);return}const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([data],{type:'application/json'}));a.download=nm;a.click()};
$('#imp').onclick=()=>$('#ji').click();
$('#ji').onchange=async e=>{try{const j=JSON.parse(await e.target.files[0].text());P=j.points||[];nid=Math.max(0,...P.map(p=>p.id));sel=0;sortP();store();syncUI();status('Сценарий загружен: '+P.length+' точек.')}catch(x){status('Не удалось прочитать файл сценария.')}};
syncUI();

// трек
$('#pick').onclick=()=>$('#fi').click();
$('#fi').onchange=async e=>{
 const f=e.target.files[0];if(!f)return;
 fname=f.name;fkey='svet:'+f.name+':'+f.size;
 au.src=URL.createObjectURL(f);status('Рисую волну…');
 try{const j=JSON.parse(localStorage.getItem(fkey)||'null');P=Array.isArray(j)?j:[]}catch(x){P=[]}
 nid=Math.max(0,...P.map(p=>p.id));sel=0;vs=0;syncUI();
 try{
  const dc=new(window.AudioContext||window.webkitAudioContext)();
  const buf=await dc.decodeAudioData(await f.arrayBuffer());dc.close();
  dur=buf.duration;const d=buf.getChannelData(0),n=Math.ceil(dur*PK),sp=Math.max(1,Math.floor(d.length/n));
  pk=new Float32Array(n);let mx=0;
  for(let i=0;i<n;i++){let m=0;for(let j=i*sp;j<(i+1)*sp&&j<d.length;j+=4){const v=Math.abs(d[j]);if(v>m)m=v}pk[i]=m;if(m>mx)mx=m}
  for(let i=0;i<n;i++)pk[i]/=mx||1;
  status('Готово. Тап по волне ставит точку, тап по линейке сверху перематывает.');
 }catch(x){status('Не удалось нарисовать волну, но трек играет: '+x.message)}
};

// волна
const cv=$('#cv'),g=cv.getContext('2d'),H=170;let W=300,dpr=1;
function resize(){dpr=window.devicePixelRatio||1;W=cv.parentElement.clientWidth;cv.width=W*dpr;cv.height=H*dpr;cv.style.width=W+'px';cv.style.height=H+'px'}
resize();addEventListener('resize',resize);
function draw(){
 g.setTransform(dpr,0,0,dpr,0,0);g.clearRect(0,0,W,H);
 const cs=getComputedStyle(document.documentElement),ink=cs.getPropertyValue('--ink'),mute=cs.getPropertyValue('--mute');
 g.fillStyle=mute;g.font='11px system-ui';
 const step=pps>=60?1:pps>=25?2:5;
 for(let s=Math.ceil(vs/step)*step;s<vs+W/pps;s+=step){const x=(s-vs)*pps;g.fillRect(x,0,1,8);g.fillText(fmt(s),x+3,20)}
 const mid=(H+24)/2,amp=(H-34)/2;
 if(pk){g.fillStyle=ink;g.globalAlpha=.5;
  for(let x=0;x<W;x++){const a=Math.floor((vs+x/pps)*PK),b=Math.max(a+1,Math.floor((vs+(x+1)/pps)*PK));let m=0;for(let j=Math.max(0,a);j<b&&j<pk.length;j++)if(pk[j]>m)m=pk[j];g.fillRect(x,mid-m*amp,1,Math.max(1,m*amp*2))}
  g.globalAlpha=1}
 P.forEach(p=>{const x=(p.t-vs)*pps;if(x<-30||x>W+30)return;
  g.fillStyle=p.k==='off'?mute:p.c;
  if(p.k!=='off'){g.globalAlpha=.3;g.fillRect(x,26,Math.max(2,p.len*pps),H-26);g.globalAlpha=1}
  g.fillRect(x-1,24,2,H-24);g.beginPath();g.arc(x,36,8,0,7);g.fill();
  if(p.id===sel){g.strokeStyle=ink;g.lineWidth=2;g.stroke()}});
 g.fillStyle=ink;g.fillRect((au.currentTime-vs)*pps-1,0,2,H);
}
let pd=null;
cv.onpointerdown=e=>{cv.setPointerCapture(e.pointerId);pd={x:e.offsetX,y:e.offsetY,vs,mv:false}};
cv.onpointermove=e=>{if(!pd)return;const dx=e.offsetX-pd.x;if(Math.abs(dx)>6)pd.mv=true;if(pd.mv){vs=Math.max(-1,pd.vs-dx/pps);hold=performance.now()+2500}};
cv.onpointerup=()=>{if(!pd)return;const d=pd;pd=null;if(d.mv)return;
 const t=vs+d.x/pps;
 if(d.y<24){au.currentTime=Math.max(0,t);return}
 let best=null,bd=18;P.forEach(p=>{const q=Math.abs((p.t-vs)*pps-d.x);if(q<bd){bd=q;best=p}});
 if(best)setSel(best.id);
 else if(mode==='pt'){if(!au.src){status('Сначала выбери трек.');return}setSel(addPoint(t).id)}};
cv.onpointercancel=()=>{pd=null};

// расчёт цвета по сценарию
function colAt(i,t){
 const p=P[i];if(p.k==='off')return[0,0,0];
 const c=hex(p.c);
 if(p.k==='flash')return c.map(x=>x*Math.max(0,1-(t-p.t)/p.len));
 const prev=i>0?colAt(i-1,p.t):[0,0,0],u=Math.min(1,(t-p.t)/p.len);
 return prev.map((x,j)=>x+(c[j]-x)*u);
}
function outAt(t){let i=-1;for(let j=0;j<P.length;j++){if(P[j].t<=t)i=j;else break}return i<0?[0,0,0]:colAt(i,t)}

// лента (ELK-BLEDOM: сервис FFF0, запись FFF3)
function setBt(on){$('#bt').classList.toggle('on',on);$('#bt').textContent=on?'Лента подключена':'Подключить ленту'}
$('#bt').onclick=async()=>{
 if(window.Ble){if(window.Ble.hasSaved()){nbOk=false;window.Ble.connect();status('Подключаюсь к сохранённой ленте…')}else openPicker();return}
 if(!navigator.bluetooth){status('Web Bluetooth недоступен. Открой страницу в Chrome на Android.');return}
 try{
  const dev=await navigator.bluetooth.requestDevice({filters:[{namePrefix:'ELK'},{namePrefix:'LEDBLE'}],optionalServices:[0xfff0]});
  dev.addEventListener('gattserverdisconnected',()=>{chr=null;setBt(false);status('Лента отключилась. Подключи её ещё раз.')});
  const srv=await dev.gatt.connect(),svc=await srv.getPrimaryService(0xfff0);
  chr=await svc.getCharacteristic(0xfff3);setBt(true);status('Лента подключена.');
 }catch(e){status('Не удалось подключиться: '+e.message)}
};
let nbOk=false,blinking=false;
function blink(){blinking=true;let i=0;const iv=setInterval(()=>{const v=i%2?0:255;window.Ble.send(v,v,v);if(++i>7){clearInterval(iv);window.Ble.send(0,0,0);blinking=false;lastSent=''}},300)}
function openPicker(){$('#pk').style.display='flex';$('#pc').style.display='none';$('#pl').style.display='block';$('#pl').textContent='Ищу ленты…';window.Ble.scan()}
window.onScan=a=>{if($('#pc').style.display==='block')return;a.sort((x,y)=>y.rssi-x.rssi);const l=$('#pl');l.textContent=a.length?'':'Пока ничего не найдено…';a.forEach(d=>{const b=document.createElement('button');b.style.cssText='width:100%;margin:4px 0';b.textContent=d.name+' …'+d.mac.slice(-5)+' · '+d.rssi+' дБ';b.onclick=()=>{status('Подключаюсь…');window.Ble.pick(d.mac)};l.appendChild(b)})};
window.onBle=(s,m)=>{
 if(s==='ok'){nbOk=true;lastSent='';setBt(true);status('Лента подключена.');if($('#pk').style.display==='flex'){$('#pl').style.display='none';$('#pc').style.display='block';blink()}}
 else if(s==='off'){nbOk=false;setBt(false);status(m)}
 else{status(m)}};
$('#pyes').onclick=()=>{window.Ble.keep();$('#pk').style.display='none';status('Лента запомнена. В следующий раз приложение подключится к ней само.')};
$('#pno').onclick=()=>{window.Ble.disconnect();nbOk=false;setBt(false);openPicker()};
$('#pcl').onclick=()=>{window.Ble.cancel();$('#pk').style.display='none'};
$('#other').onclick=()=>{window.Ble.forget();nbOk=false;setBt(false);openPicker()};
async function send(r,g2,b){
 const key=r+','+g2+','+b;
 if(window.Ble){if(!nbOk||blinking||key===lastSent)return;lastSent=key;window.Ble.send(r,g2,b);return}
 if(!chr||busy||key===lastSent)return;
 busy=true;lastSent=key;const pkt=new Uint8Array([0x7e,7,5,3,r,g2,b,0x10,0xef]);
 try{chr.writeValueWithoutResponse?await chr.writeValueWithoutResponse(pkt):await chr.writeValue(pkt)}catch(e){lastSent=''}
 busy=false;
}

let lastT=0;
function frame(now){
 requestAnimationFrame(frame);
 if(!pd&&!au.paused&&now>hold)vs=au.currentTime-W*.3/pps;
 draw();
 if(now-lastT<40)return;lastT=now;
 let rgb=[0,0,0];
 if(now<testUntil)rgb=testC;else if(!au.paused)rgb=outAt(au.currentTime+lead/1000);
 rgb=rgb.map(x=>Math.max(0,Math.min(255,Math.round(x/4)*4)));
 $('#glow').style.background=`rgb(${rgb[0]},${rgb[1]},${rgb[2]})`;
 send(rgb[0],rgb[1],rgb[2]);
}
if(window.Ble){$('#other').style.display='';if(window.Ble.hasSaved()){window.Ble.connect();status('Подключаюсь к сохранённой ленте…')}}
requestAnimationFrame(frame);
</script>
</body>
</html>
SVET_EOF
base64 -d > 'app/svet.p12' <<'SVET_EOF'
MIIJqgIBAzCCCXAGCSqGSIb3DQEHAaCCCWEEggldMIIJWTCCA/cGCSqGSIb3DQEHBqCCA+gwggPk
AgEAMIID3QYJKoZIhvcNAQcBMBwGCiqGSIb3DQEMAQMwDgQI4wFnh64LrdcCAggAgIIDsBps1XKW
KUWhT/0HACi0gKjTA6UkGkthdGWHQKRIWKhicEERJTbFQpk3g+OmYlvDxZLaf6wxUj69On8tLwCq
wOMwJKdrBzGCgalpPQbs7eqAOgk87a1G0C8b4/ayxV3/ygvk8dnUwR75NJ7r9t0W8ccBBRRtI2uk
lycFnrcV7cm2YS6K9YeqkiEm0SbdtnQ6R/qS2p4UWujI6MzQss9HR+MRCocN1uU/IAqPO75S/Cuf
GHgw82MhsoKWUPzI0Mr8bu5KDfDPJUGUbJ/LHVeE1N7YlSzaJIcyFe62lQkP/OUU3XS/IdCDT4Bp
Acpp+tXlw6TCfykuJuzUN8BZQH6hpNCKGj7T17EbI+c8LaFMNPJLpaPkL8QTZQbdy7sxdd3bPn78
4KkIuwPBhKDpKSA8Wh5Tn3nIIYrqd8tiusyY3VcSWqDVisgazHlh3fRszeXJpXEByjOy4hTZzQKU
S1hmSbEagxiOqi0H1x9fLr1s6H8sqIpkI1oVq34aUvodqCKx06KqkxagjwOTXwSaJ6AXTogQE8p9
Bu0IXY0SsGYWconVTPetclEaG69F6IE8A2niQfcO7wxrMTOCTpOmWwi4xENwrozptU8uiGdJyxEx
FwerisUFw3MhWz8cTnGeP1c1NbbKJDcYfUN/4qq++sMvMKTS3MSKKubx4Ev71ypSvAiNGTOZacva
PRXqfMtaDUKl4DodOomOKeJBK5d0PZdPSSIeAcmmaUdbGS1kACpyLS4sG12NKIKNkrfTMD233n0G
OuFXjWBx4Zf0jvjGOjMBtdt+5Y9iICJhf3D7FPbEFKWnVe56hgTaY05smrrdPRj3abelluRW0dd0
6QM1iWPTdLDr+j5bl/ZxtzKila892sff3kkThcb/nIl4b2mLCgE8AkbMQHZRKXNoeAbdWlu2Kp4g
BoiVuLck3a0zQAhlyf/CMHPF1wNuT8G7tgblCv/CVbgk3E9lkW/SktF8ntHKa+vYtg4AxOi2WJ6t
xp0JoxB5WVSo9jDGnGr7dM2hhslhaSGzRFMsDoDlQWr4YUaqmfRklH8cRiZZ1hi5ZnuYUtDXfrNH
OaVRQ34kgS+5hEVd4aS3arpRq4BUdqOs9rtvbbDz9wIUxbybERXGDra4Una207ZOsROcrypOQYE6
+jr7xGEt56YlNzL+fR9MsXnLfbkiUR6/ZdaOK/mfHCvzTb7KfTsWGajQrEdwya8atp/PEJw+HJzo
6COymR5pnJsyG6M4e2bPk7qN4gV7prBlJde7MIIFWgYJKoZIhvcNAQcBoIIFSwSCBUcwggVDMIIF
PwYLKoZIhvcNAQwKAQKgggTuMIIE6jAcBgoqhkiG9w0BDAEDMA4ECKGxOF1czBCPAgIIAASCBMhv
yRMDkvct9v7bU5o2330DgKH9gugdpUcEAKDt5iAdh1TJ37Vp4I8R7905nOoCoHEmgpI+J/37JJQA
NNAm0/GawIBBjlqMUMHJYDK0xJ293CiBfCbV1tml0EIuEe7RjyvR0lPXl8AyvDdpwoExBHjQ56ND
TAsxWp/SaGwO7wmehrJOGjnt9B2bJwFprT45OrDJwIRkptQyLC9BeoGsEJF+4OBVOVDHHwseB9NS
Cur5/jzrCnObNAE9qForT5ZBd9t0N1iR+7xjfZ3d3BzJkyeL/K51LTavibFw0Orgx+XFe9Xvvq6r
0r0l4i969b0/48zaQIjQf4vpI2OVg8jjTZSLI8Bcd1FPhyCx2RpgS7vw8XdSdrmDJ0GMN9cYcWo3
JeF6CLJPrWuRg/TM1qZ2lia5H8MZuyGC3VU6XmTcwLR1Fi6yLad8VN9YZjtzdZccUjYUOsRpOJPm
6A0NVUE0kq2i4Z1vEsJr7Whx/DLjD6ut2t0HIhTPIlCQwLdNF9uZt/hRnkh8fRcZGDMIQpwS1ZwF
UPRr5mLc81sRiY6H6JWicCVjeUJQlHNPEhsSZORQ6s4369zKNHYml+KW7EQJvmJ+ukNI+gvXcsnK
9a1HAoa8totRMxpVNpU8qMFVefB0xu//jCiSSUPTuY7cRjIrjJwY8D07VElVp4i9SfcVD6WSN6wE
OaJZMzDJ2SfjIUWzqc0nM9oU5rLQOgF3tv+t0UlxUunHrbW3EYI295m5XpiKjLH5S1gqvyjNF6R0
0OIw+cM0C8hBpq7OwSEx0urZ4qOI/g9S1vX5deeJSH7lXkKX8rKBYDRAaV+tHlXM/fNrxOK0Wr6D
FkACfvzF/qOaU8qck4IzMsjQAf9WmsIJFupZGVVuJWT8Ou8h42om+ZpNp/BBUeydUqy7RL9mTJ2J
lxf6D9kjTRoXhX4xhj7xzpqqbyn9+WH+1r8EzKfIV4Rb/z3PnqlajBQRhGi43kK6UVzU/S5ucz5J
4r9fZnAHuwoUvs3Vc/nXen4mAR314Uu2j+rc79RBNT/1ReBOUidltorNDp+/WGNmubyNruKPS8V7
DK2o5gAc9x3d65pvvm8e0poJ9hGtuccGtNjNj3GbFfKuRY8YTA7mb8F5yypGHJhmVUgIsRA0NaOx
NXjJPGJhmaEDfVu4dW7ubVlpNmhdkwl1el76aPp6wj14HW5gonaAnIQ729SIkssbVQtspafXD1+L
0z44DxC2ohZEB+qT4AmGwjvsliJ+Zco7lvKtyJprbHNEkzk0KV9b1+sZN4w4ePnFalZdFq3j2t6t
McXXtCG9YrahqkF3IBWulR0eTh6Tz2kl5U+Md5abYTCPweIWoIwCySbPzXxNCv6Bc/FYTY3xKIvF
wyQ5RLjvBZ1ybWXOEmEhtWty6SWDSdpfYNgeSNAQZWPX5f8g/rSVJFPqUrOJNvGijHm/SzGFJtSo
EdDDG5NKecj4utreQearrNU+KuxieUayqnIA6ANv83XgZaSWeQToiaLBaldYmWYALMRb/7j/prCO
ofQqdmYxEk78oOKyoG8Q0/VavRD3WkOAyUrBj7mIYqeOjjsnbdNh4Xo9+QflPagzG6hlns8wcDky
QMuew1etSxTwbwCh/zx+BXyp06fz9cGome0xPjAXBgkqhkiG9w0BCRQxCh4IAHMAdgBlAHQwIwYJ
KoZIhvcNAQkVMRYEFEtMhc+7oQY/kySfMiTjlu+EZmx6MDEwITAJBgUrDgMCGgUABBSWbWck2vQZ
LlTkcjZyR2vyNAIQwgQI5T0PkGODnrUCAggA
SVET_EOF
gradle assembleDebug --no-daemon --stacktrace
