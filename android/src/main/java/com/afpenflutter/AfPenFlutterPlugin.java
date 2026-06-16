package com.afpenflutter;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import com.afpensdk.pen.AFOTAUpdaterStatus;
import com.afpensdk.pen.DPenCtrl;
import com.afpensdk.pen.IAFPenReport;
import com.afpensdk.pen.PaperSize;
import com.afpensdk.pen.penmsg.IAFPenDotListener;
import com.afpensdk.pen.penmsg.IAFPenMsgListener;
import com.afpensdk.pen.penmsg.IAFPenOfflineDataListener;
import com.afpensdk.pen.penmsg.JsonTag;
import com.afpensdk.pen.penmsg.PenGripStyle;
import com.afpensdk.pen.penmsg.PenMsg;
import com.afpensdk.pen.penmsg.PenMsgType;
import com.afpensdk.structure.AFDot;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

public class AfPenFlutterPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {

    private MethodChannel methodChannel;
    private EventChannel dotEventChannel;
    private EventChannel penEventChannel;
    private EventChannel scanEventChannel;

    private EventChannel.EventSink dotSink;
    private EventChannel.EventSink penEventSink;
    private EventChannel.EventSink scanSink;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private Context context;
    private DPenCtrl penCtrl;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPlugin.FlutterPluginBinding binding) {
        context = binding.getApplicationContext();

        methodChannel = new MethodChannel(binding.getBinaryMessenger(), "af_pen_flutter");
        methodChannel.setMethodCallHandler(this);

        dotEventChannel = new EventChannel(binding.getBinaryMessenger(), "af_pen_flutter/dots");
        dotEventChannel.setStreamHandler(new EventChannel.StreamHandler() {
            @Override public void onListen(Object args, EventChannel.EventSink sink) { dotSink = sink; }
            @Override public void onCancel(Object args) { dotSink = null; }
        });

        penEventChannel = new EventChannel(binding.getBinaryMessenger(), "af_pen_flutter/events");
        penEventChannel.setStreamHandler(new EventChannel.StreamHandler() {
            @Override public void onListen(Object args, EventChannel.EventSink sink) { penEventSink = sink; }
            @Override public void onCancel(Object args) { penEventSink = null; }
        });

        scanEventChannel = new EventChannel(binding.getBinaryMessenger(), "af_pen_flutter/scan");
        scanEventChannel.setStreamHandler(new EventChannel.StreamHandler() {
            @Override public void onListen(Object args, EventChannel.EventSink sink) { scanSink = sink; }
            @Override public void onCancel(Object args) { scanSink = null; }
        });
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPlugin.FlutterPluginBinding binding) {
        methodChannel.setMethodCallHandler(null);
        dotEventChannel.setStreamHandler(null);
        penEventChannel.setStreamHandler(null);
        scanEventChannel.setStreamHandler(null);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {

            // ── Lifecycle ─────────────────────────────────────────────
            case "initialize":
                initializeSdk();
                result.success(null);
                break;

            // ── Scanning ──────────────────────────────────────────────
            case "startScan":
                penCtrl.btStartForPeripheralsList(context);
                result.success(null);
                break;
            case "stopScan":
                penCtrl.btStopSearchPeripheralsList();
                result.success(null);
                break;

            // ── Connection ────────────────────────────────────────────
            case "connect": {
                String address = call.argument("address");
                boolean ok = penCtrl.connect(address);
                result.success(ok);
                break;
            }
            case "disconnect":
                penCtrl.disconnect();
                result.success(null);
                break;
            case "getPenStatus":
                result.success(penCtrl.getPenStatus());
                break;
            case "getConnectedDevice":
                result.success(penCtrl.getConnectedDevice());
                break;
            case "getSdkVersion":
                result.success(penCtrl.getVersion());
                break;

            // ── Device info ───────────────────────────────────────────
            case "requestBattery":
                penCtrl.requestBatInfo();
                result.success(null);
                break;
            case "requestFirmwareVersion":
                penCtrl.requestFWVer();
                result.success(null);
                break;
            case "getFirmwareVersion":
                result.success(penCtrl.getFWVer());
                break;
            case "requestRssi":
                penCtrl.requestRssi();
                result.success(null);
                break;

            // ── Offline data ──────────────────────────────────────────
            case "getOfflineAvailableCount":
                result.success(penCtrl.getOfflineAvailableCnt());
                break;
            case "requestOfflineDataInfo":
                penCtrl.requestOfflineDataInfo();
                result.success(null);
                break;
            case "requestAllOfflineData":
                penCtrl.requestAllOfflineData();
                result.success(null);
                break;
            case "requestOfflineDataWithRange": {
                int start = call.argument("start");
                int count = call.argument("count");
                boolean ok = penCtrl.requestOfflineDataWithRange(start, count);
                result.success(ok);
                break;
            }
            case "requestDeleteOfflineData":
                penCtrl.requestDeleteOfflineData();
                result.success(null);
                break;
            case "getFlashCapacity":
                result.success(penCtrl.GetFlashCapacity());
                break;
            case "getFlashUsedAmount":
                penCtrl.GetFlashUsedAmount();
                result.success(null);
                break;

            // ── Offline section info ──────────────────────────────────
            case "requestOfflineSectionInfo": {
                String mac = call.argument("macAddress");
                penCtrl.requestOfflineSectionInfoAsync(mac);
                result.success(null);
                break;
            }
            case "setOfflineSectionInfo": {
                String mac = call.argument("macAddress");
                Map<?, ?> jsonMap = call.argument("json");
                try {
                    JSONObject json = new JSONObject(jsonMap != null ? jsonMap.toString() : "{}");
                    penCtrl.setOfflineSectionInfoAsync(mac, json);
                } catch (Exception e) {
                    result.error("JSON_ERROR", e.getMessage(), null);
                    break;
                }
                result.success(null);
                break;
            }

            // ── Paper size ────────────────────────────────────────────
            case "setPaperSize": {
                double width = ((Number) call.argument("width")).doubleValue();
                double height = ((Number) call.argument("height")).doubleValue();
                penCtrl.SetPaperSize(buildPaperSizeList((int) width, (int) height));
                result.success(null);
                break;
            }
            case "setPaperSizeMillimeter": {
                double widthMm = ((Number) call.argument("width")).doubleValue();
                double heightMm = ((Number) call.argument("height")).doubleValue();
                penCtrl.SetPaperSizeMillimeter(buildPaperSizeList(
                    (int)(widthMm / 25.4 * 600), (int)(heightMm / 25.4 * 600)));
                result.success(null);
                break;
            }

            // ── Jitter ────────────────────────────────────────────────
            case "enableJitter": {
                boolean enabled = Boolean.TRUE.equals(call.argument("enabled"));
                penCtrl.enableJitter(enabled);
                result.success(null);
                break;
            }

            // ── Power management ──────────────────────────────────────
            case "requestPowerSettings":
                penCtrl.requestGetPowerDownSetting();
                result.success(null);
                break;
            case "setPowerDownTime": {
                int minutes = call.argument("minutes");
                penCtrl.requestSetPowerDownTime(minutes);
                result.success(null);
                break;
            }
            case "setStandbyTime": {
                int seconds = call.argument("seconds");
                penCtrl.requestSetStandbyTime(seconds);
                result.success(null);
                break;
            }
            case "setPowerDownAndStandbyTime": {
                int powerDownMinutes = call.argument("powerDownMinutes");
                int standbySeconds = call.argument("standbySeconds");
                penCtrl.requestSetPowerDown_StandbyTime(powerDownMinutes, standbySeconds);
                result.success(null);
                break;
            }

            // ── Grip detection ────────────────────────────────────────
            case "enableGripNotify": {
                boolean enabled = Boolean.TRUE.equals(call.argument("enabled"));
                penCtrl.requestEnablePenGripNotify(enabled);
                result.success(null);
                break;
            }
            case "requestGripStyle":
                penCtrl.requestGetPenGripNotify();
                result.success(null);
                break;

            // ── Working mode ──────────────────────────────────────────
            case "setWorkingModeOTA":
                penCtrl.requestSetWorkingModeOTA();
                result.success(null);
                break;
            case "setWorkingModeNormal":
                penCtrl.requestSetWorkingModeNormal();
                result.success(null);
                break;
            case "setWorkingModeCalib":
                penCtrl.requestSetWorkingModeCalib();
                result.success(null);
                break;
            case "startCalibration":
                penCtrl.requestStartCalib();
                result.success(null);
                break;

            // ── OTA firmware update ───────────────────────────────────
            case "sendOtaFile": {
                byte[] bytes = call.argument("fileBytes");
                if (bytes != null) {
                    penCtrl.sendOTAFile(bytes);
                }
                result.success(null);
                break;
            }
            case "requestOtaWriteStart":
                penCtrl.requestOTAWriteStart();
                result.success(null);
                break;
            case "requestOtaUpgradeStart":
                penCtrl.requestOTAUpgradeStart();
                result.success(null);
                break;

            default:
                result.notImplemented();
        }
    }

    private void initializeSdk() {
        penCtrl = DPenCtrl.getInstance();
        penCtrl.setContext(context);

        // ── Message listener ──────────────────────────────────────────
        penCtrl.setListener(new IAFPenMsgListener() {
            @Override
            public void onReceiveMessage(PenMsg penMsg) {
                Map<String, Object> event = buildPenEvent(penMsg);
                if (event != null) {
                    mainHandler.post(() -> {
                        if (penEventSink != null) penEventSink.success(event);
                    });
                }
            }
        });

        // ── Dot listener ──────────────────────────────────────────────
        penCtrl.setDotListener(new IAFPenDotListener() {
            @Override
            public void onReceiveDot(AFDot dot) {
                Map<String, Object> dotMap = buildDotMap(dot);
                mainHandler.post(() -> {
                    if (dotSink != null) dotSink.success(dotMap);
                });
            }

            @Override
            public void onReceiveGripStyle(PenGripStyle style) {
                // grip style change during drawing — emit as event
                Map<String, Object> data = new HashMap<>();
                data.put("gripStyle", style == PenGripStyle.PenGripStyleNormal ? 1 : style == PenGripStyle.PenGripStyleReverse ? 2 : 0);
                Map<String, Object> event = new HashMap<>();
                event.put("type", "PEN_GRIP_STYLE");
                event.put("data", data);
                mainHandler.post(() -> {
                    if (penEventSink != null) penEventSink.success(event);
                });
            }
        });

        // ── Offline data listener ─────────────────────────────────────
        penCtrl.setOffLineDataListener(new IAFPenOfflineDataListener() {
            @Override
            public void offlineDataDidReceivePenData(List<AFDot> dots, JSONObject info) {
                int totalCnt = 0;
                int readedCnt = 0;
                try {
                    totalCnt = info.optInt("totalCnt", dots.size());
                    readedCnt = info.optInt("readedCnt", dots.size());
                } catch (Exception ignored) {}

                for (AFDot dot : dots) {
                    Map<String, Object> dotMap = buildDotMap(dot);
                    mainHandler.post(() -> {
                        if (dotSink != null) dotSink.success(dotMap);
                    });
                }

                final int finalRead = readedCnt;
                final int finalTotal = totalCnt;
                Map<String, Object> progressData = new HashMap<>();
                progressData.put("progress", finalRead);
                progressData.put("total", finalTotal);
                Map<String, Object> progressEvent = new HashMap<>();
                progressEvent.put("type", "OFFLINE_PROGRESS");
                progressEvent.put("data", progressData);
                mainHandler.post(() -> {
                    if (penEventSink != null) penEventSink.success(progressEvent);
                });

                if (finalRead >= finalTotal && finalTotal > 0) {
                    Map<String, Object> doneEvent = new HashMap<>();
                    doneEvent.put("type", "OFFLINE_DONE");
                    doneEvent.put("data", new HashMap<>());
                    mainHandler.post(() -> {
                        if (penEventSink != null) penEventSink.success(doneEvent);
                    });
                }
            }
        });

        // ── OTA update listener ───────────────────────────────────────
        penCtrl.setUpdaterListener(new IAFPenReport() {
            @Override
            public void onStatus(@AFOTAUpdaterStatus int status, int progress) {
                Map<String, Object> data = new HashMap<>();
                data.put("otaStatus", status);
                data.put("otaProgress", progress);

                String type;
                if (status == AFOTAUpdaterStatus.WriteOTAReady) {
                    type = "OTA_WRITE_READY";
                    // Auto-start write as native demo does
                    penCtrl.requestOTAWriteStart();
                } else if (status == AFOTAUpdaterStatus.WriteOTAReport) {
                    type = "OTA_WRITE_PROGRESS";
                } else if (status == AFOTAUpdaterStatus.WriteOTADone) {
                    type = "OTA_WRITE_DONE";
                } else if (status == AFOTAUpdaterStatus.FWWriteReport) {
                    type = "OTA_FW_PROGRESS";
                } else if (status == AFOTAUpdaterStatus.WokringModeChanged) {
                    type = "OTA_MODE_CHANGED";
                } else if (status == AFOTAUpdaterStatus.StatusUnknown) {
                    type = "OTA_ERROR";
                } else {
                    type = "OTA_STATUS_" + status;
                }

                Map<String, Object> event = new HashMap<>();
                event.put("type", type);
                event.put("data", data);
                mainHandler.post(() -> {
                    if (penEventSink != null) penEventSink.success(event);
                });
            }
        });
    }

    // ── Helpers ───────────────────────────────────────────────────────

    private List<PaperSize> buildPaperSizeList(int w, int h) {
        List<PaperSize> list = new ArrayList<>();
        PaperSize pa = new PaperSize();
        pa.width = w;
        pa.height = h;
        pa.pageFrom = 1;
        pa.pageTo = 1000000;
        pa.bookNum = 1;
        list.add(pa);
        return list;
    }

    private Map<String, Object> buildDotMap(AFDot dot) {
        Map<String, Object> map = new HashMap<>();
        map.put("type", dot.type);
        map.put("x", (double) dot.X);
        map.put("y", (double) dot.Y);
        map.put("pressure", dot.reserved1);
        map.put("page", dot.page);
        map.put("bookNo", dot.book_no);
        map.put("bookWidth", (double) dot.book_width);
        map.put("bookHeight", (double) dot.book_height);
        map.put("offset", 0);
        return map;
    }

    private Map<String, Object> buildPenEvent(PenMsg penMsg) {
        Map<String, Object> data = new HashMap<>();
        Map<String, Object> event = new HashMap<>();

        try {
            int msgType = penMsg.penMsgType;
            String type;

            if (msgType == PenMsgType.FIND_DEVICE) {
                JSONObject json = penMsg.getContentByJSONObject();
                Map<String, Object> deviceMap = new HashMap<>();
                deviceMap.put("name", json.optString(JsonTag.STRING_DEVICE_NAME, ""));
                deviceMap.put("address", json.optString(JsonTag.STRING_PEN_MAC_ADDRESS, ""));
                deviceMap.put("rssi", json.optInt(JsonTag.STRING_DEVICE_RSSI, -100));
                mainHandler.post(() -> {
                    if (scanSink != null) scanSink.success(deviceMap);
                });
                return null;

            } else if (msgType == PenMsgType.PEN_CONNECTION_TRY) {
                type = "PEN_CONNECTION_TRY";
            } else if (msgType == PenMsgType.PEN_CONNECTING) {
                type = "PEN_CONNECTING";
            } else if (msgType == PenMsgType.PEN_CONNECTION_SUCCESS) {
                type = "PEN_CONNECTION_SUCCESS";
            } else if (msgType == PenMsgType.PEN_CONNECTION_FAILURE) {
                type = "PEN_CONNECTION_FAILURE";
                try {
                    JSONObject json = penMsg.getContentByJSONObject();
                    data.put("failureReason", json.optInt(JsonTag.INT_CONNECT_FAILURE_REASON, 0));
                } catch (Exception ignored) {}
            } else if (msgType == PenMsgType.PEN_DISCONNECTED) {
                type = "PEN_DISCONNECTED";
            } else if (msgType == PenMsgType.PEN_DISCONNECTING) {
                type = "PEN_DISCONNECTING";
            } else if (msgType == PenMsgType.PEN_CONNECTION_TIMEOUT) {
                type = "PEN_CONNECTION_TIMEOUT";
            } else if (msgType == PenMsgType.PEN_CUR_BATT) {
                type = "PEN_BATTERY";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("battery", json.optInt(JsonTag.INT_BATT_VAL, 0));
                data.put("chargeStatus", json.optInt("charge_status", 0));
            } else if (msgType == PenMsgType.PEN_FW_VER) {
                type = "PEN_FIRMWARE";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("firmwareVersion", json.optString(JsonTag.STRING_PEN_FW_VERSION, ""));
            } else if (msgType == PenMsgType.PEN_RSSI) {
                type = "PEN_RSSI";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("rssi", json.optInt(JsonTag.STRING_DEVICE_RSSI, 0));
            } else if (msgType == PenMsgType.PEN_CUR_MEMOFFSET) {
                type = "PEN_OFFLINE_INFO";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("offlineCount", json.optInt(JsonTag.INT_DOTS_MEMORY_OFFSET, 0));
            } else if (msgType == PenMsgType.PEN_FLASH_USED_AMOUNT) {
                type = "PEN_FLASH_USED";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("flashUsed", json.optLong(JsonTag.LONG_FLASH_USED, 0));
            } else if (msgType == PenMsgType.PEN_DELETE_OFFLINEDATA_FINISHED) {
                type = "OFFLINE_DELETED";
            } else if (msgType == PenMsgType.PEN_REQ_GET_POWER_SETTING) {
                type = "PEN_POWER_SETTINGS";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("powerDownMinutes", json.optInt(JsonTag.INT_POWERDOWN_MINUTE, 0));
                data.put("standbySeconds", json.optInt(JsonTag.INT_STNDBY_SECOND, 0));
            } else if (msgType == PenMsgType.PEN_REQ_SET_POWERDOWN_SETTING) {
                type = "PEN_POWER_DOWN_SET";
            } else if (msgType == PenMsgType.PEN_REQ_SET_STANDBY_SETTING) {
                type = "PEN_STANDBY_SET";
            } else if (msgType == PenMsgType.PEN_REQ_GET_GRIPSTYLE
                    || msgType == PenMsgType.PEN_REQ_SET_GRIPSTYLE) {
                type = "PEN_GRIP_STYLE";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("gripStyle", json.optInt("grip_style", 0));
            } else if (msgType == PenMsgType.PEN_REQ_GET_WORKINGMODE
                    || msgType == PenMsgType.PEN_REQ_SET_WORKINGMODE) {
                type = "PEN_WORKING_MODE";
                JSONObject json = penMsg.getContentByJSONObject();
                data.put("workingMode", json.optInt("working_mode", 0));
            } else if (msgType == PenMsgType.PEN_REQ_OFFLINESECTIONINFO) {
                type = "PEN_OFFLINE_SECTION_INFO";
                data.put("offlineSectionJson", penMsg.getContent());
            } else if (msgType == PenMsgType.PEN_SET_OFFLINESECTIONINFO) {
                type = "PEN_OFFLINE_SECTION_SET";
            } else {
                type = "MSG_" + msgType;
                data.put("raw", penMsg.getContent());
            }

            event.put("type", type);
            event.put("data", data);
            return event;
        } catch (Exception e) {
            event.put("type", "MSG_" + penMsg.penMsgType);
            event.put("data", data);
            return event;
        }
    }
}
