# Third party material

The panel carries the following files inside its binary. They are assets, not code dependencies; the Go dependency is listed in `panel/go.mod`.

| Material | Where | Licence |
| --- | --- | --- |
| Geist and Geist Mono (variable fonts, latin subset, from `@fontsource-variable/geist` 5.3.0 and `@fontsource-variable/geist-mono`) by Vercel | `panel/web/fonts/*.woff2` | SIL Open Font License 1.1, the text is in `panel/web/fonts/OFL.txt` |
| Phosphor Icons 2.1.1 (`@phosphor-icons/core`, regular weight), copied as inline SVG | `panel/web/index.html`, `panel/web/favicon.svg` | MIT, Copyright (c) 2023 Phosphor Icons |
| CodeMirror 6 (`@codemirror/state`, `view`, `commands`, `autocomplete`, `language`, `search`, `lint`, `merge`, `lang-yaml`, `legacy-modes`, with Lezer, style-mod, crelt and w3c-keyname) by Marijn Haverbeke and contributors, bundled with esbuild | `panel/web/vendor/codemirror.js`, built by `scripts/codemirror` | MIT, Copyright (C) 2018-2021 by Marijn Haverbeke and others |

MIT License, Phosphor Icons: permission is hereby granted, free of charge, to any person obtaining a copy of the icons and associated documentation files, to deal in them without restriction, including the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies, subject to the inclusion of the copyright notice above and this permission notice in all copies or substantial portions. The icons are provided "as is", without warranty of any kind.

MIT License, CodeMirror: permission is hereby granted, free of charge, to any person obtaining a copy of the software and associated documentation files, to deal in the software without restriction, including the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies, subject to the inclusion of the copyright notice above and this permission notice in all copies or substantial portions. The software is provided "as is", without warranty of any kind.

## Enterprise ATT&CK® v20.1

The panel includes technique IDs, names and tactics from [MITRE ATT&CK STIX data](https://github.com/mitre-attack/attack-stix-data/tree/a8db2f52eb933c9c99060c123e088b3326d3a607). Regenerate with `python3 scripts/attack-snapshot.py /path/to/attack-stix-data`.

License
-------
The MITRE Corporation (MITRE) hereby grants you a non-exclusive, royalty-free license to use ATT&CK® for research,
development, and commercial purposes. Any copy you make for such purposes is authorized provided that you reproduce
MITRE's copyright designation and this license in any such copy.

"© 2026 The MITRE Corporation. This work is reproduced and distributed with the permission of The MITRE Corporation."

Disclaimers
-----------
MITRE does not claim ATT&CK enumerates all possibilities for the types of actions and behaviors documented as part
of its adversary model and framework of techniques. Using the information contained within ATT&CK to address or cover
full categories of techniques will not guarantee full defensive coverage as there may be undisclosed techniques or
variations on existing techniques not documented by ATT&CK.

ALL DOCUMENTS AND THE INFORMATION CONTAINED THEREIN ARE PROVIDED ON AN "AS IS" BASIS AND THE CONTRIBUTOR, THE
ORGANIZATION HE/SHE REPRESENTS OR IS SPONSORED BY (IF ANY), THE MITRE CORPORATION, ITS BOARD OF TRUSTEES, OFFICERS,
AGENTS, AND EMPLOYEES, DISCLAIM ALL WARRANTIES, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTY THAT
THE USE OF THE INFORMATION THEREIN WILL NOT INFRINGE ANY RIGHTS OR ANY IMPLIED WARRANTIES OF MERCHANTABILITY OR
FITNESS FOR A PARTICULAR PURPOSE.
