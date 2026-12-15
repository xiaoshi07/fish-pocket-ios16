"""Points the prefixes in Debug builds' debug info back at this checkout (see lldbinit here)."""
import os


def __lldb_init_module(debugger, internal_dict):
    app = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    root = os.path.dirname(app)
    pairs = [("/^src", app), ("/^native", os.path.join(root, "native")), ("/^vendor", os.path.join(root, "vendor"))]
    debugger.HandleCommand("settings append target.source-map " + " ".join(f'{prefix} "{path}"' for prefix, path in pairs))
