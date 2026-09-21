package com.saihgupr.audiohandoff

import android.graphics.drawable.Drawable
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.recyclerview.widget.RecyclerView

data class AppPickerItem(
    val packageName: String,
    val appName: String,
    val icon: Drawable? = null
)

class AppPickerAdapter(
    private val onAppSelected: (AppPickerItem) -> Unit
) : RecyclerView.Adapter<AppPickerAdapter.ViewHolder>() {

    private val items = mutableListOf<AppPickerItem>()

    fun submitList(newItems: List<AppPickerItem>) {
        items.clear()
        items.addAll(newItems)
        notifyDataSetChanged()
    }

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): ViewHolder {
        val view = LayoutInflater.from(parent.context).inflate(R.layout.item_app_picker, parent, false)
        return ViewHolder(view)
    }

    override fun onBindViewHolder(holder: ViewHolder, position: Int) {
        holder.bind(items[position])
    }

    override fun getItemCount(): Int = items.size

    inner class ViewHolder(itemView: View) : RecyclerView.ViewHolder(itemView) {
        private val ivIcon: ImageView = itemView.findViewById(R.id.iv_picker_app_icon)
        private val tvName: TextView = itemView.findViewById(R.id.tv_picker_app_name)
        private val tvPackage: TextView = itemView.findViewById(R.id.tv_picker_app_package)

        fun bind(item: AppPickerItem) {
            tvName.text = item.appName
            tvPackage.text = item.packageName
            if (item.icon != null) {
                ivIcon.setImageDrawable(item.icon)
            } else {
                ivIcon.setImageDrawable(ContextCompat.getDrawable(itemView.context, R.drawable.ic_generic_app))
            }

            itemView.setOnClickListener {
                onAppSelected(item)
            }
        }
    }
}
