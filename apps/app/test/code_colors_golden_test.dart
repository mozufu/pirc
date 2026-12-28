@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/fonts.dart';

const _source = '''
```python
# Sum the even squares.
@cached
def total(limit: int = 10) -> int:
    values = [n * n for n in range(limit) if n % 2 == 0]
    print(f"{len(values)} values")
    return sum(values)
```

```diff
@@ -1,2 +1,2 @@
-const colour = "grey";
+const colour = "blue";
```

<pre><code><span class="hljs-comment">// from raw HTML</span>
<span class="hljs-tag">&lt;<span class="hljs-name">a</span> <span class="hljs-attr">href</span>=<span class="hljs-string">"#"</span>&gt;</span> <span class="hljs-type">Type</span> <span class="hljs-unheard-of">plain</span></code></pre>
''';

void main() {
  for (final width in [375.0, 1000.0]) {
    for (final brightness in Brightness.values) {
      final name = '${width.toInt()}_${brightness.name}';
      testWidgets('code colours $name', (tester) async {
        await tester.runAsync(loadGoldenFonts);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 620);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: appTheme(brightness),
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: NativeMarkdown(source: _source),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(Scaffold),
          matchesGoldenFile('goldens/code_colors_$name.png'),
        );
      });
    }
  }
}
