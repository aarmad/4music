import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Compile l'analyse audio (`native/`) pour l'appareil visé.
void main(List<String> args) async {
  await build(args, (input, output) async {
    const chroma = 'native/chromaprint', kiss = 'native/kissfft';
    final os = input.config.buildCodeAssets ? input.config.code.targetOS : null;
    final linked = os == OS.android || os == OS.linux;
    await CBuilder.library(
      name: 'fourmusic_analyse',
      assetName: 'infos/analyse.dart',
      language: Language.cpp,
      std: 'c++17',
      cppLinkStdLib: os == OS.android ? 'c++_static' : null,
      includes: ['native', chroma, kiss],
      defines: {'CHROMAPRINT_NODLL': null, 'USE_KISSFFT': '1', '_USE_MATH_DEFINES': null, 'HAVE_ROUND': '1', 'HAVE_LRINTF': '1'},
      // Les fonctions de calcul sont à part. S'il manque quelque chose, la
      // compilation échoue, au lieu de l'appli sur le téléphone.
      libraries: [if (linked) 'm'],
      flags: [if (os == OS.windows) '/EHsc', if (linked) '-Wl,-z,defs'],
      sources: [
        'native/analyse.cpp',
        for (final f in const [
          'audio_processor', 'chroma', 'chroma_filter', 'chroma_resampler', 'chromaprint', 'fft', 'fft_lib_kissfft', //
          'fingerprint_calculator', 'fingerprint_compressor', 'fingerprint_decompressor', 'fingerprint_matcher',
          'fingerprinter', 'fingerprinter_configuration', 'image_builder', 'silence_remover', 'simhash', 'spectrum', 'utils/base64',
        ])
          '$chroma/$f.cpp',
        '$kiss/kiss_fft.c',
        '$kiss/kiss_fftr.c',
      ],
    ).run(input: input, output: output, logger: Logger('')..onRecord.listen((r) => stdout.writeln(r.message)));
  });
}
