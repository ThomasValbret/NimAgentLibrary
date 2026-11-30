## Declared text formats that can encode a structured tool call in assistant
## content when the provider did not populate `Message.toolCalls`.
## Native structured calls remain the preferred path; these labels document
## heritage extractors only.

type
  ToolCallFormat* = enum
    tcfNative      ## Provider-native `toolCalls` / function-call protocol
    tcfJsonBlock   ## Fenced ```json object with name + arguments
    tcfCogitoTags  ## DeepSeek / Cogito `<|tool…|>` tag envelopes
