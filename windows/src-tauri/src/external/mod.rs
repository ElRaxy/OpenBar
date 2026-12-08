// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! `openbar notify`, `openbar ask` and `openbar mcp` (#410): a documented
//! way for any script or agent to reach the island (docs/island-protocol.md).

pub mod cli;
pub mod client;
pub mod island;
pub mod mcp;
pub mod protocol;
