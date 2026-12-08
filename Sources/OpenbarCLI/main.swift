// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

// `openbar`, the command inside Openbar.app/Contents/Helpers (#410).
setvbuf(stdout, nil, _IOLBF, 0)
// A reader that went away (`openbar ask … | head -0`) must not end it before its exit code.
signal(SIGPIPE, SIG_IGN)
exit(OpenbarCommand.main(Array(CommandLine.arguments.dropFirst())))
