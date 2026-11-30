package com.playbridge.player.preplay

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import coil3.request.crossfade
import com.playbridge.player.ui.theme.PlayBridgeTVTheme
import com.playbridge.player.ui.theme.TvSpacing
import com.playbridge.player.ui.theme.TvText
import com.playbridge.player.ui.theme.TvTheme
import kotlinx.coroutines.delay
import playbridge.VisualMetadata

/**
 * Pre-play screen shown over the player while the stream buffers.
 *
 * The title is the whole interface. While the stream connects it fades in and out. Once the video
 * is ready it fills from left to right as the countdown runs, and playback starts when it is full.
 * OK starts it at once. With a saved place the video resumes there, and Down ([onStartOver])
 * starts from 0:00 instead, with a one-line hint saying so. Back leaves ([onBack]).
 *
 * @param launchCountdown seconds left (> 0 = ready, the title fills), 0 = starting, -1 = connecting.
 * @param choiceWindowSeconds length the host counts down from; the title fills over this time.
 */
@Composable
fun PrePlayScreen(
    metadata: VisualMetadata,
    isLaunching: Boolean = false,
    launchCountdown: Int = 0,
    onStartNow: () -> Unit,
    onBack: () -> Unit,
    resumePositionMs: Long? = null,
    @Suppress("UNUSED_PARAMETER") resumeDurationMs: Long? = null,
    onStartOver: (() -> Unit)? = null,
    choiceWindowSeconds: Int = 5,
) {
    val context = LocalContext.current
    val rootFocus = remember { FocusRequester() }
    val ready = launchCountdown > 0
    val connecting = launchCountdown < 0
    val resumeChoice = resumePositionMs != null && onStartOver != null && resumePositionMs > 0L

    LaunchedEffect(Unit) { runCatching { rootFocus.requestFocus() } }

    // The fill follows the frame clock, not an animation spec: the countdown is real time, and a
    // spec runs at the system "animator duration scale" (0.5x or off on many TVs), so the fill
    // would finish early.
    var fill by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(ready, choiceWindowSeconds) {
        if (ready) {
            fill = 0f
            val windowNanos = choiceWindowSeconds.coerceAtLeast(1) * 1_000_000_000f
            val start = withFrameNanos { it }
            while (fill < 1f) {
                fill = ((withFrameNanos { it } - start) / windowNanos).coerceIn(0f, 1f)
            }
        }
    }
    val shownFill = when {
        connecting -> 0f
        launchCountdown == 0 -> 1f
        else -> fill
    }

    // While connecting the unfilled title pulses.
    val pulse = rememberInfiniteTransition(label = "connecting")
    val pulseAlpha by pulse.animateFloat(
        initialValue = CONNECTING_ALPHA_LOW,
        targetValue = CONNECTING_ALPHA_HIGH,
        animationSpec = infiniteRepeatable(tween(1100, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "connecting alpha",
    )

    BackHandler(onBack = onBack)

    PlayBridgeTVTheme {
        val colors = TvTheme.colors
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .focusRequester(rootFocus)
                .focusable()
                .onKeyEvent { event ->
                    if (event.type != KeyEventType.KeyUp || !ready) return@onKeyEvent false
                    when (event.key) {
                        Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> {
                            onStartNow()
                            true
                        }
                        Key.DirectionDown -> if (resumeChoice) {
                            onStartOver()
                            true
                        } else {
                            false
                        }
                        else -> false
                    }
                },
        ) {
            // Full-bleed artwork. Only a black fade along the bottom, for the title, and a light one
            // at the top sit on it, so the picture stays visible. Black, not the navy surface, so
            // the artwork keeps its own colours.
            metadata.backdrop_url?.takeIf { it.isNotBlank() }?.let { backdrop ->
                AsyncImage(
                    model = ImageRequest.Builder(context)
                        .data(backdrop)
                        .crossfade(true)
                        .build(),
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                Modifier.fillMaxSize().drawBehind {
                    drawRect(
                        Brush.verticalGradient(
                            0f to Color.Black.copy(alpha = 0.4f),
                            0.22f to Color.Transparent,
                            0.44f to Color.Transparent,
                            0.74f to Color.Black.copy(alpha = 0.62f),
                            1f to Color.Black.copy(alpha = 0.9f),
                        ),
                    )
                },
            )

            // The title sits at the bottom left, its bottom edge fixed. The hint is placed on its
            // own under it, so it can appear without moving the title.
            Column(
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .padding(start = TvSpacing.screenGutter, bottom = TITLE_BOTTOM_PADDING)
                    .width(760.dp),
            ) {
                TitleBlock(
                    metadata = metadata,
                    fill = { shownFill },
                    dimAlpha = { if (connecting) pulseAlpha else UNFILLED_ALPHA },
                )
            }
            if (resumeChoice && ready) {
                Text(
                    text = "Resuming at ${formatPlaybackTime(resumePositionMs)}. Press Down to start over",
                    style = TvText.caption,
                    color = colors.onSurfaceMuted,
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(start = TvSpacing.screenGutter, bottom = HINT_BOTTOM_PADDING),
                )
            }
        }
    }
}

private val TITLE_BOTTOM_PADDING = 84.dp
private val HINT_BOTTOM_PADDING = 52.dp

private const val UNFILLED_ALPHA = 0.38f
private const val CONNECTING_ALPHA_LOW = 0.3f
private const val CONNECTING_ALPHA_HIGH = 0.95f

@Composable
private fun TitleBlock(metadata: VisualMetadata, fill: () -> Float, dimAlpha: () -> Float) {
    val colors = TvTheme.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        episodeLabel(metadata.season, metadata.episode)?.let {
            Text(it, style = TvText.settingTitle, color = colors.accent)
        }
        TitleArt(metadata, fill, dimAlpha)
        if (metadata.season != null && metadata.episode != null && !metadata.episode_title.isNullOrBlank()) {
            Text(
                text = metadata.episode_title!!,
                style = TvText.cardHeadline.copy(fontSize = 26.sp, lineHeight = 32.sp, fontWeight = FontWeight.SemiBold),
                color = colors.onSurface,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

private enum class LogoState { Loading, Loaded, Failed }

/** How long a title logo may take before the title is shown as text instead. */
private const val LOGO_WAIT_MS = 3_000L

private val LOGO_MAX_WIDTH = 520.dp
private val TITLE_HEIGHT = 120.dp

/**
 * The title as the logo image the sender passed, or as text. The text takes over when there is no
 * logo, when it fails to load, or when it is still loading after [LOGO_WAIT_MS]. While it loads the
 * slot stays empty, so the title does not show as text for a moment and then swap for the logo.
 */
@Composable
private fun TitleArt(metadata: VisualMetadata, fill: () -> Float, dimAlpha: () -> Float) {
    val logo = metadata.logo_url?.takeIf { it.isNotBlank() }
    var state by remember(logo) { mutableStateOf(if (logo == null) LogoState.Failed else LogoState.Loading) }
    // Width over height of the loaded logo, so the fill runs across the logo and not its empty slot.
    var aspect by remember(logo) { mutableFloatStateOf(0f) }
    LaunchedEffect(logo) {
        if (logo != null) {
            delay(LOGO_WAIT_MS)
            if (state == LogoState.Loading) state = LogoState.Failed
        }
    }
    if (state == LogoState.Failed) {
        FillTitle(fill = fill, dimAlpha = dimAlpha) {
            Text(
                text = metadata.title,
                style = TvText.pageTitle.copy(fontSize = 72.sp, lineHeight = 76.sp),
                color = TvTheme.colors.onSurface,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    } else {
        val width = if (aspect > 0f) minOf(LOGO_MAX_WIDTH.value, TITLE_HEIGHT.value * aspect).dp else LOGO_MAX_WIDTH
        FillTitle(
            fill = fill,
            dimAlpha = { if (state == LogoState.Loaded) dimAlpha() else 0f },
            modifier = Modifier.size(width, TITLE_HEIGHT),
            brightAlpha = { if (state == LogoState.Loaded) 1f else 0f },
        ) {
            AsyncImage(
                model = logo,
                contentDescription = metadata.title,
                contentScale = ContentScale.Fit,
                alignment = Alignment.BottomStart,
                onSuccess = { success ->
                    val size = success.painter.intrinsicSize
                    if (size.height > 0f && size.width > 0f) aspect = size.width / size.height
                    state = LogoState.Loaded
                },
                onError = { state = LogoState.Failed },
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/**
 * [content] drawn twice: dimmed underneath, and at full strength on top, clipped from the left
 * edge to [fill] of its width. Both lambdas are read while drawing, so a changing fill redraws
 * without recomposing.
 */
@Composable
private fun FillTitle(
    fill: () -> Float,
    dimAlpha: () -> Float,
    modifier: Modifier = Modifier,
    brightAlpha: () -> Float = { 1f },
    content: @Composable () -> Unit,
) {
    Box(modifier) {
        Box(Modifier.graphicsLayer { alpha = dimAlpha() }) { content() }
        Box(
            Modifier
                .graphicsLayer { alpha = brightAlpha() }
                .drawWithContent {
                    val f = fill()
                    if (f > 0f) {
                        clipRect(left = 0f, top = 0f, right = size.width * f, bottom = size.height) {
                            this@drawWithContent.drawContent()
                        }
                    }
                },
        ) { content() }
    }
}
