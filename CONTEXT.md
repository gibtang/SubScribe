# Usager

Usager is a macOS menu bar app that shows how much subscription quota remains for the user's AI coding providers, per window, with reset times.

## Language

**Provider**:
A metered AI coding service whose quota Usager displays. Claude and Codex.
_Avoid_: vendor, service, integration

**Claude**:
Anthropic's Claude Code subscription meter.
_Avoid_: Anthropic, clock code

**Codex**:
OpenAI's Codex subscription meter.
_Avoid_: GPT, ChatGPT, OpenAI

**Z.ai**:
Zhipu's GLM Coding Plan meter, authenticated by a Coding Plan API key.
_Avoid_: Zac, GLM, ZCode, Zhipu

**Usage Window**:
A recurring quota period on a Provider, tracked by its Utilization and Reset Time. Each Provider has two: the Session Window and the Weekly Window.
_Avoid_: limit, rate limit, cycle

**Session Window**:
A Provider's 5-hour rolling quota window; a new one begins with the first request after the previous window expires or resets.
_Avoid_: hourly window, hourly usage, 5h limit, session limit

**Weekly Window**:
A Provider's 7-day quota window with a fixed calendar Reset Time.
_Avoid_: weekly limit, tokens left, monthly usage

**Utilization**:
The percentage of a Usage Window's quota already consumed. The complement is what the user reads as "usage left".
_Avoid_: usage (unqualified), burn

**Reset Time**:
The moment a Usage Window's Utilization returns to zero.
_Avoid_: refresh, expiry
