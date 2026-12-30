# Third-party notices

Presto's own code is under the [MIT license](LICENSE). This file lists the code by other people that ends up inside
`Presto.app`, with the notices their licenses ask to keep with every copy. The versions are the ones pinned in
[`Package.resolved`](Packages/PrestoKit/Package.resolved); update this file when they change.

| Component | Version | License | Source |
| --- | --- | --- | --- |
| GRDB.swift | 7.12.1 | MIT | <https://github.com/groue/GRDB.swift> |
| Inflection rules from Ruby on Rails (Active Support), inside GRDB.swift | with GRDB.swift 7.12.1 | MIT | <https://github.com/rails/rails> |
| Code from the Swift open source project, inside GRDB.swift | with GRDB.swift 7.12.1 | Apache 2.0 with Runtime Library Exception | <https://www.swift.org> |
| Nuke | 12.9.0 | MIT | <https://github.com/kean/Nuke> |

Neither GRDB.swift nor Nuke brings further package dependencies into Presto. The repository holds no copy of their source:
Swift Package Manager downloads it when you build.

## GRDB.swift

```text
Copyright (C) 2015-2025 Gwendal Roué

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## Inflection rules from Ruby on Rails

GRDB.swift's `GRDB/Utils/Inflections+English.swift` adapts them and carries this notice:

```text
Copyright (c) 2005-2019 David Heinemeier Hansson

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## Code from the Swift open source project

Parts of GRDB.swift's `GRDB/Core/Cursor.swift`, `GRDB/Record/FetchableRecord.swift` and `GRDB/Record/EncodableRecord.swift`
come from the Swift project:

> Copyright (c) 2014 - 2018 (`Cursor.swift`) and 2014 - 2020 (the other two) Apple Inc. and the Swift project authors.
> Licensed under Apache License v2.0 with Runtime Library Exception.
> See <https://swift.org/LICENSE.txt> for license information.

The Runtime Library Exception allows binaries that embed portions of that code to be redistributed without attribution;
it is listed here for completeness.

## Nuke

```text
The MIT License (MIT)

Copyright (c) 2015-2026 Alexander Grebenyuk

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Not included in Presto

- **MusicKit JS**, used to show music videos, is loaded from Apple's servers when a video is played. No copy of it is in this
  repository or in the app.
- **SQLite**, **MusicKit** and the other frameworks Presto calls are part of macOS.
- **XcodeGen** is a tool used to build; it is not distributed.

## Test data

The tests of the API client use responses recorded from the Apple Music catalog: titles, names, identifiers and artwork
addresses of real recordings. Reviews, biographies and other editorial text were replaced with made-up text. That data belongs to
its owners, is not covered by Presto's MIT license and is not part of the app. The lyrics used in the tests are made up.
