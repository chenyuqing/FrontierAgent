package ai.frontier.mobile;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.IBinder;
import android.os.Build;

public final class AgentService extends Service {
    @Override public void onCreate() {
        super.onCreate();
        showForegroundNotification();
    }

    private void showForegroundNotification() {
        NotificationManager manager = getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel("agent_work", "正在执行的任务", NotificationManager.IMPORTANCE_LOW));
        PendingIntent open = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        PendingIntent stop = PendingIntent.getService(this, 1, new Intent(this, AgentService.class).setAction("cancel"), PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification notification = new Notification.Builder(this, "agent_work").setSmallIcon(R.drawable.ic_launcher)
                .setContentTitle("FrontierAgent 正在工作").setContentText("任务在这台手机上运行，点按返回查看进度")
                .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
                .addAction(new Notification.Action.Builder(null, "停止", stop).build()).build();
        if (Build.VERSION.SDK_INT >= 29) startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        else startForeground(1, notification);
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        // A rapid new task can reuse the service instance; every start must promote it.
        showForegroundNotification();
        AgentApp app = (AgentApp) getApplication();
        app.foregroundStarted();
        if (intent != null && "cancel".equals(intent.getAction())) app.cancel();
        if (!app.busy()) stopSelfResult(startId);
        return START_NOT_STICKY;
    }

    @Override public void onTimeout(int startId, int fgsType) {
        ((AgentApp) getApplication()).cancel();
        stopSelf();
    }

    @Override public IBinder onBind(Intent intent) { return null; }
}
