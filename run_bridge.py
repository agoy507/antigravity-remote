import uvicorn
import sys
import os

# Add root directory to python path
current_dir = os.path.dirname(os.path.abspath(__file__))
parent_dir = os.path.dirname(current_dir)
if parent_dir not in sys.path:
    sys.path.insert(0, parent_dir)

from antigravity_remote.bridge_server.main import app, _CLI_ARGS

if __name__ == "__main__":
    uvicorn.run(
        app,
        host=_CLI_ARGS.host,
        port=_CLI_ARGS.port,
        reload=False,
        log_level="info"
    )
