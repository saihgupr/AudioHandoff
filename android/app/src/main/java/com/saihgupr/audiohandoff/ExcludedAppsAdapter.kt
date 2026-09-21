package com.saihgupr.audiohandoff

import android.graphics.drawable.Drawable
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.recyclerview.widget.RecyclerView

data class ExcludedAppItem(
    val packageName: String,
    val appName: String,
    val icon: Drawable? = null
)

class ExcludedAppsAdapter(
    private val onRemoveClick: (ExcludedAppItem) -> Unit
) : RecyclerView.Adapter<ExcludedAppsAdapter.ViewHolder>() {

    private val items = mutableListOf<ExcludedAppItem>()

    fun submitList(newItems: List<ExcludedAppItem>) {
        items.clear()
        items.addAll(newItems)
        notifyDataSetChanged()
    }

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): ViewHolder {
        val view = LayoutInflater.from(parent.context).inflate(R.layout.item_manage_excluded_app, parent, false)
        return ViewHolder(view)
    }

    override fun onBindViewHolder(holder: ViewHolder, position: Int) {
        holder.bind(items[position])
    }

    override fun getItemCount(): Int = items.size

    inner class ViewHolder(itemView: View) : RecyclerView.ViewHolder(itemView) {
        private val ivIcon: ImageView = itemView.findViewById(R.id.iv_app_icon)
        private val tvName: TextView = itemView.findViewById(R.id.tv_app_name)
        private val tvPackage: TextView = itemView.findViewById(R.id.tv_app_package)
        private val btnRemove: Button = itemView.findViewById(R.id.btn_remove)

        fun bind(item: ExcludedAppItem) {
            tvName.text = item.appName
            tvPackage.text = item.packageName
            if (item.icon != null) {
                ivIcon.setImageDrawable(item.icon)
            } else {
                ivIcon.setImageDrawable(ContextCompat.getDrawable(itemView.context, R.drawable.ic_generic_app))
            }

            btnRemove.setOnClickListener {
                onRemoveClick(item)
            }

            itemView.setOnClickListener {
                btnRemove.performClick()
            }
        }
    }
}
