// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Discord as a second bot for the phone bridge (#497): the same bridge as
//! Telegram's, through a transport that speaks Telegram's Bot API to the
//! bridge and Discord's REST API and Gateway to Discord.

pub mod dialect;
