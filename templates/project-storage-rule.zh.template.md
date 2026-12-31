---
trigger: always_on
description: "Optional storage preference for new projects and chat files"
---

# 新文件的保存偏好

优先遵循用户本次指定的位置、当前工作区和访问权限。以下路径只适用于尚未指定位置的新文件。

- 新项目可保存在 `{{ROOT_DIR}}\<项目名>\`。
- 无项目对话生成的文件可保存在 `{{ROOT_DIR}}\non-project-chats\YYYY-MM-DD\<主题>\`。
- 同名文件应保留，另选名称，并在完成后说明实际保存位置。
- 目录不可访问或未获写入授权时，请先询问用户。此偏好不授予额外权限，不移动已有项目、聊天记录、账号、缓存或程序数据。
