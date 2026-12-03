package cl.rutaalerta.rutaalerta_movil

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var drivePlayer: TripVoice? = null
    private fun stopDriveVoice() {
        drivePlayer?.close()
        drivePlayer = null
    }
    private lateinit var vault: BiometricVault
    private lateinit var navigation: NavigationBridge
    private var pending: MethodChannel.Result? = null
    private var pendingAlerts="{}"
    private var pendingMap: MethodChannel.Result? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        vault=BiometricVault(this)
        navigation=NavigationBridge(this)
        val deviceSession = DeviceSession(this)
        val display = getSharedPreferences("rutaalerta_display", MODE_PRIVATE)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cl.rutaalerta/apariencia").setMethodCallHandler { call, result ->
            when (call.method) {
                "light" -> result.success(display.getBoolean("light", false))
                "save" -> {
                    display.edit().putBoolean("light", call.arguments == true).apply()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"cl.rutaalerta/sesion").setMethodCallHandler(deviceSession::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"cl.rutaalerta/biometria").setMethodCallHandler { call,result -> vault.handle(call,result) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"cl.rutaalerta/movilidad").setMethodCallHandler { call,result -> navigation.handle(call,result) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cl.rutaalerta/trayecto").setMethodCallHandler { call, result ->
            when (call.method) {
                "driveZoneSilence" -> { stopDriveVoice(); result.success(null) }
                "driveZoneEntered" -> {
                    if (call.argument<Boolean>("replay") == true || !TripLocationService.running) {
                        val clip = if (call.argument<Boolean>("ensayo") == true) R.raw.zona_ensayo else R.raw.zona_historica
                        val voice = drivePlayer ?: TripVoice(this).also { drivePlayer = it }
                        voice.play(clip)
                    }
                    result.success(null)
                }
                "mapLocationAllowed" -> result.success(hasLocation())
                "requestMapLocation" -> {
                    if (pendingMap != null || pending != null) result.error("busy", "Completa primero la solicitud de permisos en curso.", null)
                    else if (hasLocation()) result.success(true)
                    else {
                        pendingMap = result
                        requestPermissions(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), 732)
                    }
                }
                "start" -> {
                    pendingAlerts=call.argument<String>("alerts") ?: "{}"
                    if(pendingAlerts.length>250000){result.error("invalid","Demasiados antecedentes para este trayecto.",null);return@setMethodCallHandler}
                    if (pending != null || pendingMap != null) result.error("busy", "Ya hay una solicitud en curso.", null)
                    else {
                        val permissions = mutableListOf<String>()
                        if (!hasLocation()) {
                            permissions.add(Manifest.permission.ACCESS_FINE_LOCATION)
                            permissions.add(Manifest.permission.ACCESS_COARSE_LOCATION)
                        }
                        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) permissions.add(Manifest.permission.POST_NOTIFICATIONS)
                        if (permissions.isNotEmpty()) {
                            pending = result
                            requestPermissions(permissions.toTypedArray(), 731)
                        } else launchTrip(result)
                    }
                }
                "stop" -> {
                    stopService(Intent(this, TripLocationService::class.java))
                    TripLocationService.running = false
                    TripLocationService.lastLocation = null
                    TripLocationService.error = null
                    result.success(null)
                }
                "status" -> {
                    val loc = TripLocationService.lastLocation
                    result.success(mapOf("running" to TripLocationService.running, "lat" to loc?.latitude, "lng" to loc?.longitude, "accuracy" to loc?.accuracy?.toInt(), "error" to TripLocationService.error,"noticeCount" to TripLocationService.noticeCount,"cacheUntil" to TripLocationService.cacheUntil, "voiceState" to TripLocationService.voiceState, "grouped" to TripLocationService.grouped))
                }
                "openAttribution" -> {
                    try { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.openstreetmap.org/copyright"))); result.success(null) }
                    catch (_: Exception) { result.error("browser", "No hay un navegador disponible.", null) }
                }
                else -> result.notImplemented()
            }
        }
    }
    private fun hasLocation() = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED || checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
    private fun launchTrip(result: MethodChannel.Result) {
        if (!hasLocation()) { result.error("location", "Necesitas autorizar la ubicación para iniciar el trayecto.", null); return }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            result.error("notifications", "Autoriza las notificaciones para mantener visible el trayecto.", null); return
        }
        try { startForegroundService(Intent(this, TripLocationService::class.java).putExtra("alerts",pendingAlerts)); result.success(null) }
        catch (_: Exception) { result.error("service", "No se pudo iniciar el trayecto. Abre RutaAlerta e inténtalo de nuevo.", null) }
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 732) { val result = pendingMap; pendingMap = null; result?.success(hasLocation()) }
        if (requestCode == 731) { val result = pending; pending = null; if (result != null) launchTrip(result) }
    }
    override fun onDestroy() {
        stopDriveVoice()
        pending?.error("cancelled", "Solicitud cancelada. Vuelve a iniciar el trayecto.", null)
        pending = null
        pendingMap?.error("cancelled", "Solicitud cancelada.", null)
        pendingMap = null
        if(::vault.isInitialized)vault.cancel()
        if(::navigation.isInitialized)navigation.close()
        super.onDestroy()
    }
}
