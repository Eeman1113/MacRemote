package com.eeman1113.macremote.ui

import android.graphics.Bitmap
import android.os.Build
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeMute
import androidx.compose.material.icons.automirrored.rounded.VolumeOff
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.OndemandVideo
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.BlurredEdgeTreatment
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eeman1113.macremote.client.ArtworkImage
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.protocol.NowPlaying
import com.eeman1113.macremote.protocol.RemoteCommand
import kotlinx.coroutines.delay

@Composable
fun MediaScreen(contentPadding: PaddingValues, onChooseMac: () -> Unit) {
    val state = rememberClientState()
    Box(Modifier.fillMaxSize()) {
        ArtworkBackdrop(state.artwork)
        if (state.isConnected) {
            NowPlayingContent(contentPadding)
        } else {
            NotConnectedView(onChooseMac = onChooseMac, contentPadding = contentPadding)
        }
    }
}

/** Blurred artwork behind the player, like Music's full-screen player. Falls back to the app gradient. */
@Composable
private fun ArtworkBackdrop(artwork: ArtworkImage?) {
    AnimatedContent(
        targetState = artwork,
        contentKey = { it?.id },
        transitionSpec = { fadeIn(tween(600)) togetherWith fadeOut(tween(600)) },
        label = "backdrop",
        modifier = Modifier.fillMaxSize(),
    ) { art ->
        if (art == null) {
            Box(Modifier.fillMaxSize())
            return@AnimatedContent
        }
        val canBlur = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        val image = remember(art.id) {
            // Without RenderEffect, a tiny copy scaled up with bilinear filtering makes a soft wash.
            val source = if (canBlur) art.bitmap else Bitmap.createScaledBitmap(art.bitmap, 12, 12, true)
            source.asImageBitmap()
        }
        val saturate = remember { ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(1.4f) }) }
        Box(Modifier.fillMaxSize()) {
            Image(
                bitmap = image,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                colorFilter = saturate,
                filterQuality = FilterQuality.High,
                modifier = Modifier
                    .fillMaxSize()
                    .then(if (canBlur) Modifier.blur(60.dp, BlurredEdgeTreatment.Rectangle) else Modifier),
            )
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = if (canBlur) 0.3f else 0.45f)),
            )
        }
    }
}

@Composable
private fun NowPlayingContent(contentPadding: PaddingValues) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    val track = state.hostState?.nowPlaying
    val host = state.hostState

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(contentPadding)
            .padding(bottom = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        ConnectionPill(Modifier.padding(top = 8.dp))

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .padding(horizontal = if (state.artwork.isWide()) 20.dp else 36.dp, vertical = 20.dp),
            contentAlignment = Alignment.Center,
        ) {
            ArtworkView(artwork = state.artwork, isPlaying = track?.isPlaying ?: false)
        }

        Column(
            modifier = Modifier.padding(horizontal = 28.dp),
            verticalArrangement = Arrangement.spacedBy(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            TrackInfo(track)
            if (track != null && track.duration != null) {
                Scrubber(track) { client.send(RemoteCommand.Seek(it)) }
            }
            TransportControls(isPlaying = track?.isPlaying ?: false)
            VolumeControl()
        }

        val hint = host?.playerHint
        if (hint != null && (track == null || track.appName == "Spotify" || track.appName == "Music")) {
            HintCard(
                icon = Icons.Rounded.OndemandVideo,
                text = hint,
                modifier = Modifier.padding(horizontal = 20.dp).padding(top = 16.dp),
            )
        }
        if (host?.canPostEvents == false) {
            PermissionHint(Modifier.padding(horizontal = 20.dp).padding(top = 16.dp))
        }
        Spacer(Modifier.height(12.dp))
    }
}

@Composable
private fun ArtworkView(artwork: ArtworkImage?, isPlaying: Boolean) {
    val scale by animateFloatAsState(
        targetValue = if (isPlaying) 1f else 0.86f,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = Spring.StiffnessMediumLow),
        label = "artworkScale",
    )
    // Video thumbnails (YouTube) are shown as a 16:9 card; album art stays square.
    val isWide = artwork.isWide()
    val shape = RoundedCornerShape(if (isWide) 22.dp else 28.dp)
    AnimatedContent(
        targetState = artwork,
        contentKey = { it?.id },
        transitionSpec = { fadeIn(tween(400)) togetherWith fadeOut(tween(400)) },
        label = "artwork",
        modifier = Modifier
            .aspectRatio(if (isWide) 16f / 9f else 1f)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            },
    ) { art ->
        if (art != null) {
            val image = remember(art.id) { art.bitmap.asImageBitmap() }
            Image(
                bitmap = image,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                filterQuality = FilterQuality.High,
                modifier = Modifier
                    .fillMaxSize()
                    .shadow(30.dp, shape, ambientColor = Color.Black, spotColor = Color.Black)
                    .clip(shape),
            )
        } else {
            Box(
                Modifier
                    .fillMaxSize()
                    .glass(shape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.MusicNote,
                    contentDescription = null,
                    modifier = Modifier.size(80.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun TrackInfo(track: NowPlaying?) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        AnimatedContent(
            targetState = track?.title ?: "Nothing Playing",
            transitionSpec = { fadeIn(tween(300)) togetherWith fadeOut(tween(200)) },
            label = "title",
        ) { title ->
            Text(
                title,
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
            )
        }
        val subtitle = if (track != null) {
            listOfNotNull(track.artist, track.album).filter { it.isNotEmpty() }.joinToString(" — ").ifEmpty { track.appName }
        } else {
            "Media keys work with any app — Music, Spotify, browsers, VLC."
        }
        Text(
            subtitle,
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center,
        )
        if (track != null) {
            Row(
                modifier = Modifier
                    .padding(top = 6.dp)
                    .glass(RoundedCornerShape(percent = 50))
                    .padding(horizontal = 10.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Icon(
                    if (track.appName == "Spotify") Icons.Rounded.GraphicEq else Icons.Rounded.MusicNote,
                    contentDescription = null,
                    modifier = Modifier.size(14.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    track.appName,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun sliderColors() = SliderDefaults.colors(
    thumbColor = MaterialTheme.colorScheme.onSurface,
    activeTrackColor = MaterialTheme.colorScheme.onSurface,
    inactiveTrackColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.22f),
    disabledThumbColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.5f),
    disabledActiveTrackColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.4f),
    disabledInactiveTrackColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f),
)

/** Timeline with a locally extrapolated position, so it moves smoothly between host updates. */
@Composable
private fun Scrubber(track: NowPlaying, seek: (Double) -> Unit) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(track.isPlaying, track.sampledAtMs) {
        while (true) {
            now = System.currentTimeMillis()
            delay(500)
        }
    }
    val held = rememberHeldValue()
    val duration = maxOf(track.duration ?: 1.0, 1.0)
    val position = held.value?.toDouble() ?: track.estimatedPosition(now) ?: 0.0

    Column(
        modifier = Modifier.semantics { contentDescription = "Playback position" },
        verticalArrangement = Arrangement.spacedBy(0.dp),
    ) {
        Slider(
            value = position.toFloat().coerceIn(0f, duration.toFloat()),
            onValueChange = { held.hold(it) },
            onValueChangeFinished = {
                held.value?.let { seek(it.toDouble()) }
                // Keep showing the target until the host reports the new position.
                held.release(1_200)
            },
            valueRange = 0f..duration.toFloat(),
            enabled = track.canSeek,
            colors = sliderColors(),
        )
        Row(Modifier.fillMaxWidth()) {
            val timeStyle = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum")
            Text(formatTime(position), style = timeStyle, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.weight(1f))
            Text("-" + formatTime(duration - position), style = timeStyle, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun TransportControls(isPlaying: Boolean) {
    val client = LocalRemoteClient.current
    Row(
        horizontalArrangement = Arrangement.spacedBy(28.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        GlassCircleButton(Icons.Rounded.SkipPrevious, "Previous", size = 64.dp) {
            client.send(RemoteCommand.PreviousTrack)
        }
        GlassCircleButton(
            icon = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
            contentDescription = if (isPlaying) "Pause" else "Play",
            size = 88.dp,
            tint = RemoteColors.Indigo.copy(alpha = 0.35f),
        ) {
            client.send(RemoteCommand.PlayPause)
        }
        GlassCircleButton(Icons.Rounded.SkipNext, "Next", size = 64.dp) {
            client.send(RemoteCommand.NextTrack)
        }
    }
}

/** System volume slider that stays responsive while dragging and syncs with the Mac otherwise. */
@Composable
fun VolumeControl(modifier: Modifier = Modifier) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    val haptics = rememberHaptics()
    val held = rememberHeldValue()
    val lastSent = remember { longArrayOf(0L) }

    val isMuted = state.hostState?.isMuted ?: false
    val hostVolume = state.hostState?.volume
    val volume = held.value ?: hostVolume?.toFloat() ?: 0f
    val contentAlpha by animateFloatAsState(if (isMuted) 0.6f else 1f, label = "volumeAlpha")

    Row(
        modifier = modifier
            .fillMaxWidth()
            .alpha(contentAlpha),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        IconButton(onClick = {
            haptics.light()
            client.send(RemoteCommand.ToggleMute)
        }) {
            AnimatedContent(targetState = isMuted, label = "muteIcon") { muted ->
                Icon(
                    if (muted) Icons.AutoMirrored.Rounded.VolumeOff else Icons.AutoMirrored.Rounded.VolumeMute,
                    contentDescription = if (muted) "Unmute" else "Mute",
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        Slider(
            value = volume.coerceIn(0f, 1f),
            onValueChange = { newValue ->
                held.hold(newValue)
                // Throttle to ~20 updates a second while dragging.
                val nowMs = System.currentTimeMillis()
                if (nowMs - lastSent[0] > 50) {
                    lastSent[0] = nowMs
                    client.send(RemoteCommand.SetVolume(newValue.toDouble()))
                }
            },
            onValueChangeFinished = {
                held.value?.let { client.send(RemoteCommand.SetVolume(it.toDouble())) }
                held.release(800)
            },
            enabled = hostVolume != null,
            colors = sliderColors(),
            modifier = Modifier
                .weight(1f)
                .semantics { contentDescription = "Mac volume" },
        )
        Box(Modifier.width(48.dp), contentAlignment = Alignment.Center) {
            Icon(
                Icons.AutoMirrored.Rounded.VolumeUp,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

private fun ArtworkImage?.isWide(): Boolean =
    this != null && bitmap.height > 0 && bitmap.width.toFloat() / bitmap.height > 1.2f
