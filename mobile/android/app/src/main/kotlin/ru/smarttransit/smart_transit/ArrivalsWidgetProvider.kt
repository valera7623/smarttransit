package ru.smarttransit.smart_transit

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider

class ArrivalsWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: android.content.SharedPreferences,
    ) {
        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.arrivals_widget)
            views.setTextViewText(
                R.id.widget_title,
                widgetData.getString("widget_title", "SmartTransit"),
            )
            views.setTextViewText(
                R.id.widget_body,
                widgetData.getString("widget_body", "Откройте приложение, чтобы увидеть прибытия"),
            )
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
