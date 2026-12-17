import Config

# Native build tools have no role in the browser.
config :popcorn, exclude_priv: [brotli: "**/*", file_system: "**/*"]
