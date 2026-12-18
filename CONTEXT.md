# SubScribe

SubScribe is a macOS menu bar app that shows how much subscription quota remains for the user's AI coding providers, per window, with reset times.

## Language

**Provider**:
A metered AI coding service whose quota SubScribe displays. Claude and Codex.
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

**Channel**:
A distribution route with its own licensing mechanics: Direct (license key), App Store (Unlock purchase), or Setapp (active subscription).
_Avoid_: store, platform, flavor

**Trial**:
The 30-day full-feature evaluation period on the Direct and App Store channels, tracked from first launch.
_Avoid_: demo, free version

**License**:
Proof of purchase on the Direct channel: a key activated once online, with the activation cached on device and revalidated in the background. Grant is lifetime, minor updates included, up to 5 personal Macs.
_Avoid_: DRM, serial, activation (activation is the act, License is the grant)

**Credit Balance**:
A metered service's prepaid allowance that depletes as it is used and never resets (OpenRouter credits, DataForSEO funds). Tracked by remaining amount and burn rate.
_Avoid_: quota, limit, window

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
