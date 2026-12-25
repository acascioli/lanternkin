package app

import android.Manifest.permission.CAMERA
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraUnavailableException
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.InitializationException
import androidx.camera.core.Preview
import androidx.camera.core.UseCaseGroup
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.lifecycle.awaitInstance
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.porchlightmap.mobile.BuildConfig
import com.google.zxing.BinaryBitmap
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import kit.PairingProblem
import kit.Scanned
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.launch
import java.util.concurrent.Executors

/** Reads one code with the camera. The permission is asked only here. */
@Composable
fun ScanPage(name: String, close: () -> Unit, found: (Scanned) -> Unit) {
    val model = LocalModel.current
    val asker = LocalAsker.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var isAllowed by remember { mutableStateOf(context.isGranted(CAMERA)) }
    var isRefused by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<PairingProblem?>(null) }
    var isWorking by remember { mutableStateOf(false) }
    val question = rememberLauncherForActivityResult(RequestPermission()) {
        isAllowed = it
        isRefused = !it
    }
    LaunchedEffect(Unit) { if (!isAllowed) question.launch(CAMERA) }
    // It can be allowed in the settings meanwhile.
    LifecycleResumeEffect(Unit) {
        isAllowed = context.isGranted(CAMERA)
        onPauseOrDispose {}
    }

    fun read(text: String) {
        if (isWorking || problem != null) return
        isWorking = true
        scope.launch {
            try {
                found(model.scan(text, name))
            } catch (e: PairingProblem) {
                problem = e
            } finally {
                isWorking = false
            }
        }
    }

    Page(say("Inquadra il codice", "Scan the code"), close, Icons.close, say("Chiudi", "Close")) {
        val current = problem
        if (current != null) {
            ProblemCard(current.explanation) { problem = null }
        } else if (isRefused && !isAllowed) {
            Body(
                say(
                    "Lanternkin non può usare la fotocamera. Il permesso si cambia nelle impostazioni del telefono.",
                    "Lanternkin cannot use the camera. You can change this in the settings of the phone.",
                ),
            )
            BigButton(say("Apri Impostazioni", "Open Settings"), Modifier.fillMaxWidth()) { asker.openAppSettings() }
        } else {
            val label = say("Fotocamera. Punta il telefono verso lo schermo dell'altro.", "Camera. Point the phone at the other screen.")
            Box(
                Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(30.dp)).background(Color.Black)
                    .clearAndSetSemantics { contentDescription = label },
                Alignment.Center,
            ) {
                if (isAllowed && !isWorking) Camera(::read)
                if (isWorking) CircularProgressIndicator(color = Color.White)
                Box(Modifier.fillMaxSize().padding(44.dp).border(4.dp, theme.lamp, RoundedCornerShape(22.dp)))
            }
            Soft(say("Tieni l'altro schermo dentro il riquadro.", "Keep the other screen inside the frame."))
            if (BuildConfig.DEBUG) PastedCode(::read)
        }
    }
}

/** The emulator has no camera that can see the other phone. */
@Composable
private fun PastedCode(read: (String) -> Unit) {
    var text by remember { mutableStateOf("") }
    BasicTextField(
        text, { text = it }, Modifier.fillMaxWidth(), textStyle = Letters.body.copy(color = theme.ink), singleLine = true,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { read(text) },
    ) { field ->
        Box(Modifier.background(theme.fill, RoundedCornerShape(14.dp)).padding(14.dp)) {
            if (text.isEmpty()) Soft(say("Solo per le prove: incolla il codice", "Only for tests: paste the code"))
            field()
        }
    }
}

@Composable
private fun Camera(found: (String) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val tell by rememberUpdatedState(found)
    val view = remember { PreviewView(context).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE } }
    AndroidView({ view }, Modifier.fillMaxSize())
    LaunchedEffect(owner) {
        val worker = Executors.newSingleThreadExecutor()
        try {
            val camera = ProcessCameraProvider.awaitInstance(context)
            val preview = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
            val codes = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            codes.setAnalyzer(worker) { image ->
                val text = image.use(::readCode)
                if (text != null) view.post { tell(text) }
            }
            try {
                val both = UseCaseGroup.Builder().addUseCase(preview).addUseCase(codes).build()
                camera.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, both)
                awaitCancellation()
            } finally {
                camera.unbind(preview, codes)
            }
        } catch (_: IllegalArgumentException) {
            // No camera on the back: the frame stays black.
        } catch (_: InitializationException) {
        } catch (_: CameraUnavailableException) {
        } finally {
            worker.shutdown()
        }
    }
}

/** The first plane is the light alone, without colours: it is all that a code needs. */
private fun readCode(image: ImageProxy): String? {
    val plane = image.planes[0]
    val bytes = ByteArray(plane.buffer.remaining()).also { plane.buffer.get(it) }
    if (bytes.size < plane.rowStride * (image.height - 1) + image.width) return null
    // The last row can come without its padding.
    val whole = bytes.copyOf(plane.rowStride * image.height)
    val light = PlanarYUVLuminanceSource(whole, plane.rowStride, image.height, 0, 0, image.width, image.height, false)
    return try {
        QRCodeReader().decode(BinaryBitmap(HybridBinarizer(light))).text
    } catch (_: ReaderException) {
        null
    }
}
