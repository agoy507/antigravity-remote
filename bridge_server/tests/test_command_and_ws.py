import asyncio
from antigravity_remote.bridge_server.src.execution.command_runner import CommandRunner
from antigravity_remote.bridge_server.src.streaming.websocket_hub import WebSocketHub

def test_command_runner_executes_and_streams():
    async def _test():
        runner = CommandRunner()
        output_chunks = []
        
        async def on_chunk(stream_type: str, data: str):
            output_chunks.append((stream_type, data))

        exit_code = await runner.run_command(
            command="echo Hello Antigravity",
            on_output=on_chunk
        )

        assert exit_code == 0
        joined = "".join(chunk[1] for chunk in output_chunks)
        assert "Hello Antigravity" in joined

    asyncio.run(_test())

def test_websocket_hub_broadcast_and_replay():
    async def _test():
        hub = WebSocketHub(max_history=50)
        
        # Broadcast event
        await hub.broadcast(
            channel="system",
            event="TEST_EVENT",
            payload={"message": "hello"}
        )
        
        history = hub.get_history("system")
        assert len(history) == 1
        assert history[0]["event"] == "TEST_EVENT"
        assert history[0]["payload"]["message"] == "hello"

    asyncio.run(_test())
