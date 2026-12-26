---
trigger: always_on
description: "Default Antigravity projects to {{ROOT_DIR}}\\<project> and non-project chats to {{ROOT_DIR}}\\non-project-chats\\YYYY-MM-DD\\<topic> instead of the C: drive."
---

# Default Project & Non-Project Chat Storage Path (Custom Drive)

Use `{{ROOT_DIR}}\` as the unified root directory to keep the system drive (`C:`) clean:

- **When an active workspace or explicit user path is set**: Respect the active workspace or user-specified path; never move folders the user asked to keep in place (e.g. Desktop folders).
- **Non-project chats (no active workspace and no custom path specified)**:
  - Save all generated files, scripts, drafts, screenshots, media assets (images/video/audio), and deliverables by local date under:
    `{{ROOT_DIR}}\non-project-chats\YYYY-MM-DD\<short-topic>\`
  - For multi-file tasks, organize into `outputs\` (final deliverables) and `work\` (intermediate scripts/files).
  - **Never** write user outputs to the default `C:` scratch directory, Desktop, or system temp folders unless explicitly requested.
- **New standalone projects**:
  - Always create a dedicated folder under `{{ROOT_DIR}}\<project-name>\`.
  - Report the path in your reply and remind the user they can add it to **Projects** as an active workspace.
- **Tool-mandated internal staging**: Only use internal directories strictly required by built-in tools (such as session artifacts or browser upload staging); keep real source files and final outputs under `{{ROOT_DIR}}\`.
- **Large caches & dependencies**: Store heavy downloads, caches, or rendered media inside the project folder or `{{ROOT_DIR}}\_cache\` instead of `C:`.
