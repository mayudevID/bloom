enum AppFlavor { prod, dev }

AppFlavor appFlavorFromNative(String? value) {
  if (value == 'prod') return AppFlavor.prod;
  if (value == 'dev') return AppFlavor.dev;
  if (value == null || value.isEmpty) {
    throw StateError(
      'No application flavor was supplied by the native build. '
      'Build with --flavor prod or --flavor dev.',
    );
  }
  throw StateError('Unsupported application flavor "$value".');
}
