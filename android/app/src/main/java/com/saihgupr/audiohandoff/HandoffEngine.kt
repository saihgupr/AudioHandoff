package com.saihgupr.audiohandoff

data class NodeState(
    val id: String,
    val name: String,
    val holding: Boolean,
    val btLinked: Boolean,
    val playing: Boolean,
    val intentClock: Long,
    val manualSummon: Boolean,
    val autoTransfer: Boolean
)

enum class OwnerReason(val wireName: String) {
    MANUAL_SUMMON("manual_summon"),
    SINGLE_PLAYER("single_player"),
    AUTO_TRANSFER("auto_transfer"),
    HOLDER_DEFENDING("holder_defending"),
    KEEP_IDLE_HOLDER("keep_idle_holder"),
    NONE("none")
}

data class OwnerDecision(
    val ownerId: String?,
    val reason: OwnerReason
)

object HandoffEngine {
    private fun isHigher(a: NodeState, b: NodeState): Boolean {
        return if (a.intentClock != b.intentClock) {
            a.intentClock > b.intentClock
        } else {
            a.id > b.id
        }
    }

    private fun best(nodes: List<NodeState>): NodeState? {
        var best: NodeState? = null
        for (node in nodes) {
            if (best == null || isHigher(node, best)) {
                best = node
            }
        }
        return best
    }

    fun resolveDesiredOwner(nodes: List<NodeState>): OwnerDecision {
        val currentHolder = best(nodes.filter { it.holding })

        val bestManual = best(nodes.filter { it.manualSummon })
        if (bestManual != null) {
            val supersededByNewPlay = nodes.any {
                it.playing && it.intentClock > bestManual.intentClock
            }
            if (!supersededByNewPlay) {
                return OwnerDecision(bestManual.id, OwnerReason.MANUAL_SUMMON)
            }
        }

        val playingNodes = nodes.filter { it.playing }
        if (playingNodes.isEmpty()) {
            return if (currentHolder != null) {
                OwnerDecision(currentHolder.id, OwnerReason.KEEP_IDLE_HOLDER)
            } else {
                OwnerDecision(null, OwnerReason.NONE)
            }
        }

        if (currentHolder != null && currentHolder.playing) {
            if (!currentHolder.autoTransfer) {
                return OwnerDecision(currentHolder.id, OwnerReason.HOLDER_DEFENDING)
            }
            val winner = best(playingNodes)!!
            val reason = if (winner.id == currentHolder.id) {
                OwnerReason.HOLDER_DEFENDING
            } else {
                OwnerReason.AUTO_TRANSFER
            }
            return OwnerDecision(winner.id, reason)
        }

        if (currentHolder != null) {
            val eligible = playingNodes.filter { it.intentClock >= currentHolder.intentClock }
            val winner = best(eligible)
            if (winner != null) {
                return OwnerDecision(winner.id, OwnerReason.SINGLE_PLAYER)
            }
            return OwnerDecision(currentHolder.id, OwnerReason.KEEP_IDLE_HOLDER)
        }

        val winner = best(playingNodes)!!
        return OwnerDecision(winner.id, OwnerReason.SINGLE_PLAYER)
    }
}
