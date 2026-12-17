# Third party material

The panel carries the following files inside its binary. They are assets, not code dependencies; the Go dependency is listed in `panel/go.mod`.

| Material | Where | Licence |
| --- | --- | --- |
| Geist and Geist Mono (variable fonts, latin subset, from `@fontsource-variable/geist` 5.3.0 and `@fontsource-variable/geist-mono`) by Vercel | `panel/web/fonts/*.woff2` | SIL Open Font License 1.1, the text is in `panel/web/fonts/OFL.txt` |
| Phosphor Icons 2.1.1 (`@phosphor-icons/core`, regular weight), copied as inline SVG | `panel/web/index.html`, `panel/web/favicon.svg` | MIT, Copyright (c) 2023 Phosphor Icons |
| CodeMirror 6 (`@codemirror/state`, `view`, `commands`, `autocomplete`, `language`, `search`, `lint`, `merge`, `lang-yaml`, `legacy-modes`, with Lezer, style-mod, crelt and w3c-keyname) by Marijn Haverbeke and contributors, bundled with esbuild | `panel/web/vendor/codemirror.js`, built by `scripts/codemirror` | MIT, Copyright (C) 2018-2021 by Marijn Haverbeke and others |

MIT License, Phosphor Icons: permission is hereby granted, free of charge, to any person obtaining a copy of the icons and associated documentation files, to deal in them without restriction, including the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies, subject to the inclusion of the copyright notice above and this permission notice in all copies or substantial portions. The icons are provided "as is", without warranty of any kind.

MIT License, CodeMirror: permission is hereby granted, free of charge, to any person obtaining a copy of the software and associated documentation files, to deal in the software without restriction, including the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies, subject to the inclusion of the copyright notice above and this permission notice in all copies or substantial portions. The software is provided "as is", without warranty of any kind.
