{{flutter_js}}
{{flutter_build_config}}

for (const build of _flutter.buildConfig.builds) {
  if (typeof build.mainJsPath === 'string') {
    build.mainJsPath = `${build.mainJsPath}?v=3`;
  }
}

_flutter.loader.load({
  serviceWorkerSettings: null,
});
