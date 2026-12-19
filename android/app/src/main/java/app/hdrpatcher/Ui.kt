@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)

package app.hdrpatcher

import android.net.Uri
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.compose.PlayerSurface
import androidx.media3.ui.compose.SURFACE_TYPE_SURFACE_VIEW
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File

private val Amber = Color(0xFFF2B544)

@Composable
fun AppTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val dark = isSystemInDarkTheme()
    val scheme = when {
        android.os.Build.VERSION.SDK_INT >= 31 -> if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        dark -> darkColorScheme(primary = Amber, onPrimary = Color(0xFF2A1A00))
        else -> lightColorScheme(primary = Color(0xFF7A5900))
    }
    MaterialExpressiveTheme(colorScheme = scheme, content = content)
}

@Composable
fun App(engine: Engine, activity: MainActivity, shared: Uri?, onShared: () -> Unit) {
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var copying by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }

    fun import(uri: Uri?) {
        if (uri == null) return
        copying = true
        scope.launch {
            try {
                engine.open(activity.copyIn(uri))
            } catch (e: Exception) {
                snackbar.showSnackbar(e.message ?: "This video couldn't be opened.")
            } finally {
                copying = false
            }
        }
    }

    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { import(it) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { import(it) }
    val pickPhoto = { photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly)) }
    val pickFile = { files.launch(arrayOf("video/*", "application/x-matroska")) }

    LaunchedEffect(shared) {
        if (shared != null && !engine.busy) {
            import(shared)
            onShared()
        }
    }
    LaunchedEffect(engine.error) {
        engine.error?.let {
            snackbar.showSnackbar(it)
            engine.error = null
        }
    }

    val scroll = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    Scaffold(
        modifier = Modifier.nestedScroll(scroll.nestedScrollConnection),
        topBar = {
            LargeFlexibleTopAppBar(
                title = { Text("HDR Patcher") },
                subtitle = { Text("SDR to HDR10, on device") },
                actions = {
                    if (engine.source != null && !engine.busy) {
                        IconButton(onClick = engine::reset) {
                            Icon(Icons.Outlined.Delete, contentDescription = "Clear video")
                        }
                    }
                    Box {
                        IconButton(onClick = { menu = true }) {
                            Icon(Icons.Outlined.MoreVert, contentDescription = "More")
                        }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            listOf(
                                "Follow on TikTok" to "https://www.tiktok.com/@spiritownsyou",
                                "Join the Discord" to "https://discord.gg/3CRdpaeNFD",
                                "Source code" to "https://github.com/spiritwtf/hdrmethod",
                            ).forEach { (label, url) ->
                                DropdownMenuItem(
                                    text = { Text(label) },
                                    trailingIcon = { Icon(Icons.AutoMirrored.Outlined.OpenInNew, null) },
                                    onClick = {
                                        menu = false
                                        activity.openLink(url)
                                    },
                                )
                            }
                        }
                    }
                },
                scrollBehavior = scroll,
            )
        },
        bottomBar = {
            BottomActions(
                engine = engine,
                copying = copying,
                pickPhoto = pickPhoto,
                pickFile = pickFile,
                save = { file ->
                    scope.launch {
                        val message = try {
                            "Saved to ${activity.saveToMovies(file)}"
                        } catch (e: Exception) {
                            e.message ?: "Saving failed."
                        }
                        snackbar.showSnackbar(message)
                    }
                },
                share = activity::share,
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            EngineHost(engine)
            if (engine.source == null && !copying) {
                Welcome()
            } else {
                Workspace(engine, copying)
            }
        }
    }
}

@Composable
private fun EngineHost(engine: Engine) {
    // The engine must stay attached so its timers keep running.
    AndroidView(
        factory = { engine.webView.also { (it.parent as? android.view.ViewGroup)?.removeView(it) } },
        modifier = Modifier.size(1.dp).alpha(0.01f),
    )
}

@Composable
private fun Welcome() {
    Column(
        Modifier.fillMaxSize().padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Surface(
            shape = RoundedCornerShape(36.dp),
            color = MaterialTheme.colorScheme.surfaceContainerHigh,
            modifier = Modifier.size(128.dp),
        ) {
            Glyph(Modifier.padding(30.dp))
        }
        Spacer(Modifier.size(28.dp))
        Text(
            "Make it HDR",
            style = MaterialTheme.typography.headlineLarge,
            fontWeight = FontWeight.SemiBold,
        )
        Spacer(Modifier.size(10.dp))
        Text(
            "Turn a regular video into 10-bit HEVC with BT.2020 and PQ. Everything happens on this phone; nothing is uploaded.",
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.size(64.dp))
    }
}

@Composable
fun Glyph(modifier: Modifier = Modifier) {
    val muted = MaterialTheme.colorScheme.outline
    val light = MaterialTheme.colorScheme.onSurfaceVariant
    Canvas(modifier.fillMaxSize()) {
        val unit = size.width / 560f
        val bottom = size.height / 2 + 298 * unit
        listOf(0f to 250f, 152f to 410f, 304f to 320f, 456f to 596f).forEachIndexed { index, (x, height) ->
            drawRoundRect(
                color = when (index) {
                    1 -> light
                    3 -> Amber
                    else -> muted
                },
                topLeft = Offset(x * unit, bottom - height * unit),
                size = Size(104 * unit, height * unit),
                cornerRadius = CornerRadius(52 * unit),
            )
        }
    }
}

@Composable
private fun Workspace(engine: Engine, copying: Boolean) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Preview(engine)

        Section {
            ListItem(
                headlineContent = {
                    Text(engine.source?.name ?: "Importing video", maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                },
                supportingContent = {
                    val file = engine.source
                    when {
                        copying -> Text("Importing")
                        engine.phase == Phase.Loading -> Text(engine.status)
                        file != null -> Text(Formatter.formatFileSize(LocalContext.current, file.length()))
                    }
                },
                leadingContent = { Icon(Icons.Outlined.Movie, null) },
                trailingContent = {
                    if (copying || engine.phase == Phase.Loading) LoadingIndicator(Modifier.size(40.dp))
                },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            )
        }

        if (engine.rows.isNotEmpty()) {
            Section {
                Column(Modifier.padding(start = 20.dp, end = 20.dp, top = 18.dp, bottom = 12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Intensity", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                        Text(
                            "${engine.intensity.toInt()}%",
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                    Slider(
                        value = engine.intensity,
                        onValueChange = { engine.intensity = it },
                        valueRange = 0f..100f,
                        enabled = !engine.busy,
                    )
                    Text(
                        "Peak brightness from 100 to 1000 nits. At 0% the video is still converted to 10-bit BT.2020 PQ.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (!engine.sdr) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.surfaceContainerHighest)
                    ListItem(
                        headlineContent = { Text("Convert anyway") },
                        supportingContent = {
                            Text("This video is already HDR. Only turn this on if you know it's really SDR.")
                        },
                        trailingContent = {
                            Switch(checked = engine.force, onCheckedChange = { engine.force = it }, enabled = !engine.busy)
                        },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    )
                }
            }

            warning(engine)?.let { text ->
                Card(
                    colors = CardDefaults.cardColors(
                        containerColor = MaterialTheme.colorScheme.tertiaryContainer,
                        contentColor = MaterialTheme.colorScheme.onTertiaryContainer,
                    ),
                    shape = RoundedCornerShape(24.dp),
                ) {
                    Row(Modifier.padding(18.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Icon(Icons.Outlined.Warning, null)
                        Text(text, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }

            if (engine.phase == Phase.Done) {
                Section(title = "Result") {
                    Detail("File", engine.output?.name.orEmpty())
                    Detail("Size", engine.outputStats)
                    Detail("Time", elapsed(engine.finishedIn))
                    Detail("Format", "HEVC Main 10 · BT.2020 · PQ")
                }
            }

            Section(title = "Details") {
                engine.rows.forEach { Detail(it.label, it.value) }
            }
        }
        Spacer(Modifier.size(12.dp))
    }
}

@Composable
private fun Section(title: String? = null, content: @Composable () -> Unit) {
    Column {
        if (title != null) {
            Text(
                title,
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 20.dp, bottom = 8.dp, top = 8.dp),
            )
        }
        Card(
            shape = RoundedCornerShape(24.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer),
        ) {
            Column(Modifier.padding(vertical = 4.dp)) { content() }
        }
    }
}

@Composable
private fun Detail(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp)) {
        Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.width(120.dp))
        Text(
            value,
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.End,
            modifier = Modifier.weight(1f),
        )
    }
}

private fun warning(engine: Engine): String? {
    val parts = buildList {
        if (!engine.encoder) add("This phone's WebView can't run the multithreaded encoder. Update Android System WebView from the Play Store and try again.")
        if (!engine.dimensionsOk) add("The video's size couldn't be read, so it can't be converted.")
        if (engine.inferred && engine.sdr) add("Some color tags are missing, so the video is treated as BT.709 SDR.")
        if (engine.downscaled) add("Larger than 1080p, so it will be scaled to ${engine.outputSize}.")
    }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" ")
}

private fun elapsed(millis: Long): String {
    val seconds = millis / 1000
    return "%d:%02d".format(seconds / 60, seconds % 60)
}

@Composable
private fun Preview(engine: Engine) {
    val context = LocalContext.current
    val player = remember { ExoPlayer.Builder(context).build().apply { repeatMode = Player.REPEAT_MODE_ONE } }
    var playing by remember { mutableStateOf(false) }
    var showResult by remember { mutableIntStateOf(0) }
    var aspect by remember { mutableStateOf(16f / 9f) }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                playing = isPlaying
            }

            override fun onVideoSizeChanged(videoSize: androidx.media3.common.VideoSize) {
                if (videoSize.width > 0 && videoSize.height > 0) {
                    aspect = videoSize.width * videoSize.pixelWidthHeightRatio / videoSize.height
                }
            }
        }
        player.addListener(listener)
        onDispose {
            player.removeListener(listener)
            player.release()
        }
    }

    val file: File? = if (showResult == 1 && engine.output != null) engine.output else engine.source
    LaunchedEffect(file) {
        if (file == null) {
            player.stop()
            return@LaunchedEffect
        }
        val position = player.currentPosition
        val resume = player.playWhenReady
        player.setMediaItem(MediaItem.fromUri(Uri.fromFile(file)), position)
        player.prepare()
        player.playWhenReady = resume
    }
    LaunchedEffect(engine.output) {
        showResult = if (engine.output != null) 1 else 0
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(
            Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(28.dp)).background(Color.Black),
            contentAlignment = Alignment.Center,
        ) {
            PlayerSurface(
                player = player,
                surfaceType = SURFACE_TYPE_SURFACE_VIEW,
                modifier = Modifier.aspectRatio(aspect.coerceIn(0.3f, 4f)),
            )
            FilledTonalIconButton(
                onClick = { if (playing) player.pause() else player.play() },
                modifier = Modifier.align(Alignment.BottomEnd).padding(12.dp).size(52.dp),
                colors = IconButtonDefaults.filledTonalIconButtonColors(
                    containerColor = Color.Black.copy(alpha = 0.55f),
                    contentColor = Color.White,
                ),
            ) {
                Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (playing) "Pause" else "Play")
            }
        }
        if (engine.output != null) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                listOf("Original", "HDR10").forEachIndexed { index, label ->
                    SegmentedButton(
                        selected = showResult == index,
                        onClick = { showResult = index },
                        shape = SegmentedButtonDefaults.itemShape(index, 2),
                    ) { Text(label) }
                }
            }
        }
    }
}

@Composable
private fun BottomActions(
    engine: Engine,
    copying: Boolean,
    pickPhoto: () -> Unit,
    pickFile: () -> Unit,
    save: (File) -> Unit,
    share: (File) -> Unit,
) {
    val tall = Modifier.fillMaxWidth().heightIn(min = 56.dp)
    AnimatedContent(
        targetState = if (copying) Phase.Loading else engine.phase,
        label = "actions",
        modifier = Modifier.navigationBarsPadding(),
    ) { phase ->
        Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            when (phase) {
                Phase.Empty -> {
                    Button(onClick = pickPhoto, modifier = tall, shapes = ButtonDefaults.shapes()) {
                        Icon(Icons.Outlined.PhotoLibrary, null)
                        Spacer(Modifier.size(10.dp))
                        Text("Choose a video", style = MaterialTheme.typography.titleMedium)
                    }
                    FilledTonalButton(onClick = pickFile, modifier = tall, shapes = ButtonDefaults.shapes()) {
                        Icon(Icons.Outlined.Folder, null)
                        Spacer(Modifier.size(10.dp))
                        Text("Browse files", style = MaterialTheme.typography.titleMedium)
                    }
                }
                Phase.Loading -> Spacer(Modifier.size(1.dp))
                Phase.Ready -> Button(
                    onClick = engine::convert,
                    enabled = engine.canConvert,
                    modifier = tall,
                    shapes = ButtonDefaults.shapes(),
                ) {
                    Icon(Icons.Outlined.AutoAwesome, null)
                    Spacer(Modifier.size(10.dp))
                    Text("Convert to HDR10", style = MaterialTheme.typography.titleMedium)
                }
                Phase.Converting -> Converting(engine)
                Phase.Done -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Button(
                        onClick = { engine.output?.let(save) },
                        modifier = Modifier.weight(1f).heightIn(min = 56.dp),
                        shapes = ButtonDefaults.shapes(),
                    ) {
                        Icon(Icons.Outlined.Download, null)
                        Spacer(Modifier.size(10.dp))
                        Text("Save to Movies", style = MaterialTheme.typography.titleMedium)
                    }
                    FilledIconButton(
                        onClick = { engine.output?.let(share) },
                        modifier = Modifier.size(56.dp),
                        colors = IconButtonDefaults.filledTonalIconButtonColors(),
                    ) {
                        Icon(Icons.Outlined.Share, "Share")
                    }
                }
            }
        }
    }
}

@Composable
private fun Converting(engine: Engine) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(engine.startedAt) {
        while (true) {
            now = System.currentTimeMillis()
            delay(1000)
        }
    }
    Surface(
        shape = RoundedCornerShape(28.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
    ) {
        Row(
            Modifier.padding(start = 20.dp, end = 12.dp, top = 16.dp, bottom = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row {
                    Text(
                        engine.status,
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        elapsed(now - engine.startedAt),
                        style = MaterialTheme.typography.titleSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                val progress = engine.progress
                if (progress != null) {
                    LinearWavyProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                } else {
                    LinearWavyProgressIndicator(modifier = Modifier.fillMaxWidth())
                }
            }
            FilledTonalIconButton(onClick = engine::cancel, modifier = Modifier.size(48.dp), shape = CircleShape) {
                Icon(Icons.Outlined.Close, "Cancel")
            }
        }
    }
}
