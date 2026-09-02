package com.saihgupr.audiohandoff

import android.content.Context
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.recyclerview.widget.RecyclerView

class LogAdapter(private val context: Context) : RecyclerView.Adapter<LogAdapter.LogViewHolder>() {

    private val logs = mutableListOf<LogItem>()

    fun submitList(newLogs: List<LogItem>) {
        logs.clear()
        logs.addAll(newLogs)
        notifyDataSetChanged()
    }

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): LogViewHolder {
        val view = LayoutInflater.from(parent.context).inflate(R.layout.item_log, parent, false)
        return LogViewHolder(view)
    }

    override fun onBindViewHolder(holder: LogViewHolder, position: Int) {
        holder.bind(logs[position])
    }

    override fun getItemCount(): Int = logs.size

    inner class LogViewHolder(itemView: View) : RecyclerView.ViewHolder(itemView) {
        private val tvTime: TextView = itemView.findViewById(R.id.tv_log_time)
        private val tvTag: TextView = itemView.findViewById(R.id.tv_log_tag)
        private val tvSender: TextView = itemView.findViewById(R.id.tv_log_sender)
        private val tvMessage: TextView = itemView.findViewById(R.id.tv_log_message)

        fun bind(item: LogItem) {
            tvTime.text = item.timestamp
            tvTag.text = item.tag
            tvSender.text = item.sender
            tvMessage.text = if (item.count > 1) "${item.message} (x${item.count})" else item.message

            val tagColor = when (item.tag) {
                "REQUEST", "CONNECT" -> ContextCompat.getColor(context, R.color.colorPrimary)
                "RELEASE", "YIELD" -> ContextCompat.getColor(context, R.color.colorSecondary)
                "PLAY" -> ContextCompat.getColor(context, R.color.status_playing)
                "ERROR" -> ContextCompat.getColor(context, R.color.colorError)
                "ANNOUNCE" -> ContextCompat.getColor(context, R.color.status_connecting)
                else -> ContextCompat.getColor(context, R.color.text_secondary)
            }
            tvTag.setTextColor(tagColor)
        }
    }
}
