package com.saihgupr.audiohandoff

import android.bluetooth.BluetoothDevice
import android.content.Context
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.CheckBox
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.recyclerview.widget.RecyclerView

class DeviceAdapter(
    private val context: Context,
    private val onItemClick: (BluetoothDevice) -> Unit,
    private val onItemLongClick: (BluetoothDevice) -> Unit
) : RecyclerView.Adapter<DeviceAdapter.DeviceViewHolder>() {

    private val devices = mutableListOf<BluetoothDevice>()
    private val bluetoothController = BluetoothController.getInstance(context)

    fun submitList(newDevices: List<BluetoothDevice>) {
        devices.clear()
        // Sort so that checked/managed devices appear at the top of the list
        val sorted = newDevices.sortedWith(
            compareByDescending<BluetoothDevice> {
                val name = it.name ?: ""
                val address = it.address ?: ""
                Prefs.isHeadphoneManaged(context, name, address)
            }.thenBy { it.name ?: "" }
        )
        devices.addAll(sorted)
        notifyDataSetChanged()
    }

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): DeviceViewHolder {
        val view = LayoutInflater.from(parent.context).inflate(R.layout.item_device, parent, false)
        return DeviceViewHolder(view)
    }

    override fun onBindViewHolder(holder: DeviceViewHolder, position: Int) {
        holder.bind(devices[position])
    }

    override fun getItemCount(): Int = devices.size

    inner class DeviceViewHolder(itemView: View) : RecyclerView.ViewHolder(itemView) {
        private val tvName: TextView = itemView.findViewById(R.id.tv_device_name)
        private val tvAddress: TextView = itemView.findViewById(R.id.tv_device_address)
        private val tvStatus: TextView = itemView.findViewById(R.id.tv_device_status)
        private val cbManaged: CheckBox = itemView.findViewById(R.id.cb_managed)

        fun bind(device: BluetoothDevice) {
            val name = device.name ?: "Unknown Device"
            val address = device.address ?: ""

            tvName.text = name
            tvAddress.text = address

            val isManaged = Prefs.isHeadphoneManaged(context, name, address)
            cbManaged.isChecked = isManaged

            val state = bluetoothController.getConnectionState(device)
            when (state) {
                android.bluetooth.BluetoothProfile.STATE_CONNECTED -> {
                    tvStatus.text = "CONNECTED"
                    tvStatus.setTextColor(ContextCompat.getColor(context, R.color.status_connected))
                    tvStatus.backgroundTintList = ContextCompat.getColorStateList(context, R.color.badge_bg)
                }
                android.bluetooth.BluetoothProfile.STATE_CONNECTING -> {
                    tvStatus.text = "CONNECTING"
                    tvStatus.setTextColor(ContextCompat.getColor(context, R.color.status_connecting))
                }
                else -> {
                    tvStatus.text = if (isManaged) "MANAGED" else "PAIRED"
                    tvStatus.setTextColor(ContextCompat.getColor(context, R.color.text_secondary))
                }
            }

            itemView.setOnClickListener {
                onItemClick(device)
            }

            itemView.setOnLongClickListener {
                onItemLongClick(device)
                true
            }
        }
    }
}
