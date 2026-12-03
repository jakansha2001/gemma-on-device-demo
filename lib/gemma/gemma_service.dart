import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:gemma_vision_demo/gemma/model_catalog.dart';

/// Owns the one loaded copy of Gemma 4 for the whole app.
///
/// Model *weights* are the expensive thing — 2.6 GB of them. A session is
/// cheap by comparison: just its own conversation context. So the app loads
/// the model once here and every screen calls [openChat] for an independent
/// dialogue on top of it. Screens close their own chat on dispose; nobody
/// closes the model.
///
/// This is what `openChat` (0.16.2) bought us — before it, two independent
/// conversations meant either loading the weights twice or clearing history
/// every time you switched screens.
class GemmaService {
  GemmaService._();
  static final GemmaService instance = GemmaService._();

  InferenceModel? _model;

  bool get isModelLoaded => _model != null;

  /// True once the file is on disk. Cheap — no weights are read.
  Future<bool> isInstalled() =>
      FlutterEdgeAi.isModelInstalled(Models.llmFilename);

  /// Download + register the model. Idempotent: if the file is already on
  /// disk, flutter_edge_ai detects it and skips straight to marking it active.
  Future<void> install({void Function(int percent)? onProgress}) async {
    var builder =
        FlutterEdgeAi.installModel(
          modelType: Models.llmModelType,
          fileType: Models.llmFileType,
        ).fromNetwork(
          Models.llmUrl,
          // Android only: run the download as a foreground service with a
          // progress notification, so Android is less likely to pause a 2.6 GB
          // download when the app goes to the background.
          foreground: true,
        );
    if (onProgress != null) builder = builder.withProgress(onProgress);
    await builder.install();
  }

  /// Load the weights (or return the already-loaded model).
  Future<InferenceModel> loadModel() async {
    if (_model != null) return _model!;
    // Both media flags are set here, for every screen, on purpose. Changing
    // an argument to getActiveModel closes the loaded model and loads a new
    // one, so a screen that asked for audio while another asked for images
    // would pay 2.6 GB of reload on every navigation. Gemma 4 loads the
    // vision and audio encoders on demand anyway.
    _model = await FlutterEdgeAi.getActiveModel(
      maxTokens: Models.llmMaxTokens,
      preferredBackend: PreferredBackend.gpu,
      supportImage: true,
      maxNumImages: 1,
      supportAudio: true,
    );
    return _model!;
  }

  /// A conversation on the shared model.
  ///
  /// [tools], [enableThinking] and the media flags are per-chat, so the
  /// vision screen, the function-calling screen and the voice loop can each
  /// configure the same model differently.
  ///
  /// [supportAudio] lets a chat take a recording directly — Gemma 4 hears
  /// audio, so the voice loop can skip speech-to-text altogether.
  ///
  /// Every chat opens the same way now, media or not.
  ///
  /// It did not used to. On `flutter_edge_ai_litertlm` 1.19 a concurrent
  /// `openChat()` session replayed its history as text when the engine
  /// switched between sessions, so it could carry neither images nor audio
  /// and rejected both with "Image/audio input is not supported on
  /// concurrent (openSession) .litertlm sessions". Anything multimodal had
  /// to go through `createChat()`, which owned the model's single primary
  /// session.
  ///
  /// litertlm 1.20.0 moved sessions onto core's `openEngineSession`, and
  /// `openChat` took the model's own type and media with it. That error
  /// string is no longer anywhere in the engine and `createChat` is
  /// deprecated until 3.0.0, so the branch is gone: one path now serves the
  /// vision screen, the tools screen and the voice loop alike.
  Future<InferenceChat> openChat({
    bool supportImage = false,
    bool supportAudio = false,
    double? temperature,
    int? topK,
    double? topP,
    bool enableThinking = false,
    List<Tool> tools = const [],
    String? systemInstruction,
    int? maxOutputTokens,
  }) async {
    final model = await loadModel();
    return model.openChat(
      // Per-chat overrides: the voice loop runs tighter than the screens.
      temperature: temperature ?? Models.llmTemperature,
      topK: topK ?? Models.llmTopK,
      topP: topP ?? Models.llmTopP,
      supportImage: supportImage,
      supportAudio: supportAudio,
      tools: tools,
      supportsFunctionCalls: tools.isNotEmpty,
      enableThinking: enableThinking,
      // Without this the chat defaults to ModelType.gemmaIt and Gemma 4's
      // native tool-call tokens are never routed correctly.
      modelType: Models.llmModelType,
      systemInstruction: systemInstruction,
      maxOutputTokens: maxOutputTokens,
    );
  }

  Future<void> disposeModel() async {
    await _model?.close();
    _model = null;
  }
}
