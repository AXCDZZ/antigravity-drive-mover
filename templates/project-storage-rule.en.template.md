---
trigger: always_on
description: "Optional storage preference for new projects and chat files"
---

# Storage preferences for new files

Follow the user's current request, active workspace and granted access first. Use these suggestions only for new files without a specified location.

- New projects can go in `{{ROOT_DIR}}\<project>\`.
- Files created in non-project conversations can go in `{{ROOT_DIR}}\non-project-chats\YYYY-MM-DD\<topic>\`.
- Preserve existing names by choosing a new name when needed. Report the actual path on completion.
- Ask the user if the location is unavailable or access is missing. This preference grants no additional permissions. Leave existing projects, chat history, credentials, caches and app data in place.
