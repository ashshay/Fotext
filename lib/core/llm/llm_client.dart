import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'anthropic_adapter.dart';
import 'gemini_adapter.dart';
import 'openai_adapter.dart';
import 'provider_models.dart';

/// 一次流式请求的取消令牌；上层点「停止生成」时 cancel()。
///
/// 适配器在每一轮读流循环里检查它，命中就安静收尾（最后一个 chunk 带 done），
/// 上层不需要 try/catch。
class LlmCancelToken {
  bool _cancelled = false;
  String _reason = '';
  final Set<void Function()> _listeners = <void Function()>{};

  bool get isCancelled => _cancelled;
  String get reason => _reason;

  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancel([String reason = '']) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    for (final fn in List<void Function()>.of(_listeners)) {
      try {
        fn();
      } on Object {
        // 忽略单个取消监听异常，保证底层请求与定时器继续释放。
      }
    }
    _listeners.clear();
  }

  /// 已取消时抛出内部哨兵异常，只会被适配器自己吞掉。
  void throwIfCancelled() {
    if (_cancelled) throw const _LlmCancelled();
  }
}

/// 默认的流式无有效输出空闲超时（3 分钟；仅心跳包不刷新计时）。
const Duration defaultLlmIdleTimeout = Duration(minutes: 3);

/// 为流式响应增加「无有效输出自动中止」保护。
///
/// 只有收到非空 `delta` 或 `reasoning` 时才刷新计时；服务端纯保活心跳或空块不会
/// 刷新计时。超时后触发 [onTimeout]、取消 [cancelToken] 并吐出一条带中文说明的
/// 错误 chunk，随后安静关闭流。
Stream<LlmChunk> watchStreamIdleTimeout(
  Stream<LlmChunk> source, {
  required Duration timeout,
  required LlmCancelToken cancelToken,
  void Function()? onTimeout,
}) {
  if (timeout <= Duration.zero) return source;
  late StreamController<LlmChunk> controller;
  StreamSubscription<LlmChunk>? sub;
  Timer? timer;
  var closed = false;

  void finish() {
    if (closed) return;
    closed = true;
    timer?.cancel();
    timer = null;
    unawaited(sub?.cancel());
    if (!controller.isClosed) {
      unawaited(controller.close());
    }
  }

  void armTimer() {
    timer?.cancel();
    timer = Timer(timeout, () {
      if (closed || cancelToken.isCancelled) return;
      final label = timeout.inSeconds >= 60 && timeout.inSeconds % 60 == 0
          ? '${timeout.inMinutes} 分钟'
          : (timeout.inSeconds > 0
                ? '${timeout.inSeconds} 秒'
                : '${timeout.inMilliseconds} 毫秒');
      onTimeout?.call();
      cancelToken.cancel('timeout');
      if (!controller.isClosed) {
        controller.add(
          LlmChunk(
            error: '连续 $label 未收到有效输出（可能断流或模型无响应），已自动中止并保留已生成内容',
            done: true,
          ),
        );
      }
      finish();
    });
  }

  controller = StreamController<LlmChunk>(
    onListen: () {
      armTimer();
      sub = source.listen(
        (chunk) {
          if (closed) return;
          if (chunk.hasOutput) armTimer();
          controller.add(chunk);
          if (chunk.done || chunk.error != null) finish();
        },
        onError: (Object err, StackTrace st) {
          if (closed) return;
          controller.addError(err, st);
          finish();
        },
        onDone: finish,
      );
    },
    onCancel: () {
      finish();
      // 显式返回绑定当前 Zone 的已完成 Future，避免 await for 中 break 回退到
      // root zone 的 Future._nullFuture（影响 FakeAsync / runZonedGuarded 恢复）。
      return Future<void>.value();
    },
  );
  return controller.stream;
}

class _LlmCancelled implements Exception {
  const _LlmCancelled();
}

/// 配置类错误（缺 key、路由写错、找不到服务商）。消息直接给 UI 显示。
class LlmConfigException implements Exception {
  LlmConfigException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 请求类错误：网络通了但服务端拒绝 / 协议层报错。
class LlmRequestException implements Exception {
  LlmRequestException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 三个适配器的统一接口。
abstract class LlmAdapter {
  LlmProtocol get protocol;

  /// 以 SSE 流式返回增量。网络/协议错误以 LlmChunk.error 的形式作为流的最后一项给出，
  /// 不要把异常抛给 UI（UI 只处理 chunk.error）。
  Stream<LlmChunk> stream(LlmRequest request, {LlmCancelToken? cancelToken});

  /// 拉取服务商可用模型列表（GET /models）；不支持时返回空列表而不是抛错。
  Future<List<String>> listModels(ProviderConfig provider);

  /// 首字延迟与吐字速度测量：发一句极短提示，返回 TTFT(ms) 与 tok/s。
  Future<({int ttftMs, double tokensPerSecond, String sample})> ping(
    LlmRequest request,
  );
}

/// 把 baseUrl 收尾的斜杠去掉（各家配置里手填的地址经常带 `/`）。
String normalizeBaseUrl(String baseUrl) {
  var base = baseUrl.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  return base;
}

/// 请求头里是否已有某个键（大小写不敏感）。
bool hasHeaderKey(Map<String, String> headers, String name) {
  final lower = name.toLowerCase();
  return headers.keys.any((key) => key.toLowerCase() == lower);
}

/// SSE / JSON 里万能取值：null 安全转字符串。
String jsonText(Object? value) {
  if (value == null) return '';
  if (value is String) return value;
  return '$value';
}

/// SSE / JSON 里万能取值：null 安全转整数。
int jsonInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

/// 把任意切分的字节块还原成完整 SSE 行。
///
/// SSE 的一行经常被网络切成两个包，甚至把一个汉字（3 字节）切成两半：
/// 这里按字节缓存半行，只在见到 `\n` 之后才解码整段——`0x0A` 绝不会出现在
/// UTF-8 多字节序列内部，所以「见到换行就解码」永远解的是合法字节边界。
class SseLineDecoder {
  final List<int> _pending = <int>[];

  /// 喂一块字节，返回本次凑齐的完整行（可能为空）。
  List<String> add(List<int> bytes) {
    if (bytes.isEmpty) return const <String>[];
    _pending.addAll(bytes);
    final lastBreak = _pending.lastIndexOf(0x0A);
    if (lastBreak < 0) return const <String>[];
    final complete = utf8.decode(
      _pending.sublist(0, lastBreak + 1),
      allowMalformed: true,
    );
    _pending.removeRange(0, lastBreak + 1);
    return const LineSplitter().convert(complete);
  }

  /// 流结束时把没有换行收尾的最后半行也交出去。
  List<String> close() {
    if (_pending.isEmpty) return const <String>[];
    final tail = utf8.decode(_pending, allowMalformed: true);
    _pending.clear();
    final lines = const LineSplitter().convert(tail);
    if (lines.isEmpty) {
      return tail.trim().isEmpty ? const <String>[] : <String>[tail];
    }
    return lines;
  }
}

/// 读到前 [maxBytes] 个字节就停，用于把 4xx/5xx 的响应体摘要塞进 error chunk。
Future<String> _readPrefix(
  Stream<Uint8List> stream, {
  int maxBytes = 500,
}) async {
  final builder = BytesBuilder(copy: false);
  try {
    await for (final chunk in stream) {
      builder.add(chunk);
      if (builder.length >= maxBytes) break;
    }
  } catch (error) {
    // 响应体还没读完连接就断了：把已读到的部分和断流原因一起交出去，别让错误信息空着。
    builder.add(utf8.encode('（响应体读取中断：$error）'));
  }
  var text = utf8.decode(builder.takeBytes(), allowMalformed: true).trim();
  if (text.length > 500) text = text.substring(0, 500);
  return text;
}

String _describeError(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    final detail = error.message?.trim() ?? '';
    if (status != null) {
      return '网络请求失败（HTTP $status）${detail.isEmpty ? '' : '：$detail'}';
    }
    return '网络请求失败（${error.type.name}）${detail.isEmpty ? '' : '：$detail'}';
  }
  return '请求失败：$error';
}

/// 三家协议的公共底座：POST → ResponseBody.stream → 逐行解析。
///
/// 子类只需要实现三件事：`parseLine`（怎么解析一行）、`stream` 的 URL/请求体/请求头。
abstract class SseAdapterBase implements LlmAdapter {
  SseAdapterBase({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  Dio get dio => _dio;

  /// 解析一行 SSE；null 表示这行没内容（空行、心跳、`event:` 行）。
  LlmChunk? parseLine(String line);

  /// 把多行的解析结果合并成一个 chunk —— 单测与「一次性解析」共用同一套逻辑。
  LlmChunk parseSseLinesForTest(Iterable<String> lines) {
    var merged = const LlmChunk();
    for (final line in lines) {
      final chunk = parseLine(line);
      if (chunk != null) merged = merged.merge(chunk);
    }
    return merged;
  }

  /// 发起流式 POST，把每个完整行交给 [parseLine]。
  ///
  /// 所有异常都转成最后一个带 error 的 chunk，流的订阅方永远只会看到数据。
  Stream<LlmChunk> postSse({
    required String url,
    required Map<String, Object?> body,
    required Map<String, String> headers,
    LlmCancelToken? cancelToken,
  }) async* {
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled');
    }

    cancelToken?.addListener(onCancel);
    try {
      cancelToken?.throwIfCancelled();
      final response = await dio.post<dynamic>(
        url,
        data: body,
        cancelToken: dioCancel,
        options: Options(
          responseType: ResponseType.stream,
          headers: headers,
          // 4xx/5xx 也走正常返回，我们自己去读响应体前 500 字。
          validateStatus: (_) => true,
        ),
      );
      cancelToken?.throwIfCancelled();

      final status = response.statusCode ?? 0;
      final raw = response.data;
      final body0 = raw is ResponseBody ? raw : null;

      if (status < 200 || status >= 300) {
        final detail = body0 == null ? '' : await _readPrefix(body0.stream);
        yield LlmChunk(
          error: 'HTTP $status${detail.isEmpty ? '' : '：$detail'}',
          done: true,
        );
        return;
      }
      if (body0 == null) {
        yield const LlmChunk(error: '服务端没有返回流式响应体', done: true);
        return;
      }

      final decoder = SseLineDecoder();
      var finished = false;

      await for (final bytes in body0.stream) {
        cancelToken?.throwIfCancelled();
        for (final line in decoder.add(bytes)) {
          final chunk = parseLine(line);
          if (chunk == null) continue;
          yield chunk;
          if (chunk.done || chunk.error != null) {
            finished = true;
            break;
          }
        }
        if (finished) break;
      }

      if (!finished) {
        for (final line in decoder.close()) {
          final chunk = parseLine(line);
          if (chunk == null) continue;
          yield chunk;
          if (chunk.done || chunk.error != null) {
            finished = true;
            break;
          }
        }
      }

      if (!finished) yield const LlmChunk(done: true);
    } on _LlmCancelled {
      yield const LlmChunk(done: true);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel ||
          (cancelToken?.isCancelled ?? false)) {
        yield const LlmChunk(done: true);
      } else {
        yield LlmChunk(error: _describeError(error), done: true);
      }
    } catch (error) {
      yield LlmChunk(error: _describeError(error), done: true);
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  /// 发起非流式 JSON POST，等待完整响应后通过 [parseResponse] 吐出单条结束 chunk。
  Stream<LlmChunk> postJson({
    required String url,
    required Map<String, Object?> body,
    required Map<String, String> headers,
    required LlmChunk Function(Map<String, Object?> decoded) parseResponse,
    LlmCancelToken? cancelToken,
  }) async* {
    final dioCancel = CancelToken();
    void onCancel() {
      if (!dioCancel.isCancelled) dioCancel.cancel('cancelled');
    }

    cancelToken?.addListener(onCancel);
    try {
      cancelToken?.throwIfCancelled();
      final response = await dio.post<dynamic>(
        url,
        data: body,
        cancelToken: dioCancel,
        options: Options(
          responseType: ResponseType.plain,
          headers: headers,
          validateStatus: (_) => true,
        ),
      );
      cancelToken?.throwIfCancelled();
      final status = response.statusCode ?? 0;
      final rawData = response.data;
      final text = rawData is String
          ? rawData.trim()
          : (rawData is List<int>
                ? utf8.decode(rawData, allowMalformed: true).trim()
                : jsonEncode(rawData));
      if (status < 200 || status >= 300) {
        final detail = text.length > 500 ? text.substring(0, 500) : text;
        yield LlmChunk(
          error: 'HTTP $status${detail.isEmpty ? '' : '：$detail'}',
          done: true,
        );
        return;
      }
      Object? decoded;
      try {
        decoded = rawData is Map ? rawData : jsonDecode(text);
      } on Object catch (error) {
        yield LlmChunk(error: '解析非流式响应失败：$error', done: true);
        return;
      }
      if (decoded is! Map) {
        yield const LlmChunk(error: '服务端返回的非流式响应格式不正确', done: true);
        return;
      }
      final parsed = parseResponse(decoded.cast<String, Object?>());
      yield LlmChunk(
        delta: parsed.delta,
        reasoning: parsed.reasoning,
        done: true,
        promptTokens: parsed.promptTokens,
        completionTokens: parsed.completionTokens,
        cachedTokens: parsed.cachedTokens,
        finishReason: parsed.finishReason,
        error: parsed.error,
      );
    } on _LlmCancelled {
      yield const LlmChunk(done: true);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel ||
          (cancelToken?.isCancelled ?? false)) {
        yield const LlmChunk(done: true);
      } else {
        yield LlmChunk(error: _describeError(error), done: true);
      }
    } catch (error) {
      yield LlmChunk(error: _describeError(error), done: true);
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  @override
  Future<({int ttftMs, double tokensPerSecond, String sample})> ping(
    LlmRequest request,
  ) async {
    final watch = Stopwatch()..start();
    var ttft = -1;
    var completionTokens = 0;
    final text = StringBuffer();

    await for (final chunk in stream(request)) {
      if (chunk.completionTokens > 0) completionTokens = chunk.completionTokens;
      if (chunk.error != null) break;
      if (chunk.delta.isEmpty) continue;
      if (ttft < 0) ttft = watch.elapsedMilliseconds;
      text.write(chunk.delta);
    }
    watch.stop();

    final sample = text.toString().trim();
    final elapsed = watch.elapsedMilliseconds;
    // 服务端没报用量时按「中文约 1.5 字一个 token」估算，够用于展示吐字速度。
    final tokens = completionTokens > 0
        ? completionTokens
        : (sample.length / 1.5).round();
    final speed = (elapsed <= 0 || tokens <= 0) ? 0.0 : tokens * 1000 / elapsed;

    return (
      ttftMs: ttft < 0 ? elapsed : ttft,
      tokensPerSecond: (speed * 10).round() / 10,
      sample: sample,
    );
  }
}

/// 调度门面：按路由（`providerId::model`）找到服务商，交给对应协议的适配器。
class LlmClient {
  LlmClient({
    required this.providersLoader,
    Dio? dio,
    Map<LlmProtocol, LlmAdapter>? adapters,
  }) : _dio = dio ?? Dio(),
       _injected = adapters;

  /// 读当前启用的服务商（由上层注入，通常是 store.providers）。
  final Future<List<ProviderConfig>> Function() providersLoader;

  final Dio _dio;
  final Map<LlmProtocol, LlmAdapter>? _injected;
  final Map<LlmProtocol, LlmAdapter> _resolved = <LlmProtocol, LlmAdapter>{};

  LlmAdapter adapterFor(LlmProtocol protocol) {
    final injected = _injected?[protocol];
    if (injected != null) return injected;
    return _resolved.putIfAbsent(
      protocol,
      () => switch (protocol) {
        LlmProtocol.openai => OpenAiAdapter(dio: _dio),
        LlmProtocol.anthropic => AnthropicAdapter(dio: _dio),
        LlmProtocol.gemini => GeminiAdapter(dio: _dio),
      },
    );
  }

  /// 按 id 找服务商；找不到或没配 key 时抛 LlmConfigException（带中文 message）。
  Future<ProviderConfig> providerById(String id) async {
    final providers = await providersLoader();
    for (final provider in providers) {
      if (provider.id != id) continue;
      if (!provider.isConfigured) {
        throw LlmConfigException('服务商「${provider.name}」还没有填写 API Key');
      }
      return provider;
    }
    throw LlmConfigException('找不到服务商「$id」，请先在设置里添加渠道');
  }

  /// 走一条路由（`providerId::model`）发请求；target 为空时抛 LlmConfigException。
  ///
  /// 注意：异常会在订阅这条流时以 stream error 的形式抛出（async* 语义）。
  Stream<LlmChunk> streamRoute(
    String route,
    LlmRequest Function(ProviderConfig provider, String model) build, {
    LlmCancelToken? cancelToken,
  }) async* {
    final raw = route.trim();
    final target = RouteTarget.parse(raw);
    if (target == null) {
      throw LlmConfigException(
        raw.isEmpty ? '还没有选择模型路由' : '模型路由「$raw」格式不对，应该形如 providerId::model',
      );
    }
    final provider = await providerById(target.providerId);
    final request = build(provider, target.model);
    yield* adapterFor(
      provider.protocol,
    ).stream(request, cancelToken: cancelToken);
  }

  /// 简易对话：把 system + 一轮用户消息拼成 LlmRequest 并收集完整结果。
  Future<({String text, String reasoning, LlmChunk usage})> complete(
    LlmRequest request, {
    LlmCancelToken? cancelToken,
  }) async {
    final text = StringBuffer();
    final reasoning = StringBuffer();
    var prompt = 0;
    var completion = 0;
    var cached = 0;
    var finish = '';

    final adapter = adapterFor(request.provider.protocol);
    await for (final chunk in adapter.stream(
      request,
      cancelToken: cancelToken,
    )) {
      final error = chunk.error;
      if (error != null) throw LlmRequestException(error);
      if (chunk.delta.isNotEmpty) text.write(chunk.delta);
      if (chunk.reasoning.isNotEmpty) reasoning.write(chunk.reasoning);
      prompt += chunk.promptTokens;
      completion += chunk.completionTokens;
      cached += chunk.cachedTokens;
      if (chunk.finishReason.isNotEmpty) finish = chunk.finishReason;
    }

    return (
      text: text.toString(),
      reasoning: reasoning.toString(),
      usage: LlmChunk(
        promptTokens: prompt,
        completionTokens: completion,
        cachedTokens: cached,
        finishReason: finish,
        done: true,
      ),
    );
  }

  /// 测速：TTFT + tok/s。
  Future<({int ttftMs, double tokensPerSecond, String sample})> pingRoute(
    String route, {
    String prompt = '写一句话描述雨后的城市。',
  }) async {
    final raw = route.trim();
    final target = RouteTarget.parse(raw);
    if (target == null) {
      throw LlmConfigException(
        raw.isEmpty ? '还没有选择模型路由' : '模型路由「$raw」格式不对，应该形如 providerId::model',
      );
    }
    final provider = await providerById(target.providerId);
    final request = LlmRequest(
      provider: provider,
      model: target.model,
      messages: <LlmMessage>[LlmMessage(LlmRole.user, prompt)],
      maxTokens: 96,
      temperature: 0.7,
    );
    return adapterFor(provider.protocol).ping(request);
  }
}
