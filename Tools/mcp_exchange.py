"""Exercise the installed stdio server and the iPhone notebook codec together."""

import asyncio
import os
import subprocess
import sys
from pathlib import Path
from xml.etree import ElementTree


def compare_mcp(folder: Path, probe: Path) -> None:
    import mcp

    work = folder / "MCP home"
    drive = work / "Test Drive"
    drive.mkdir(parents=True)
    home = {
        key: str(work)
        for key in (
            "HOME",
            "USERPROFILE",
            "XDG_CONFIG_HOME",
            "APPDATA",
            "CFFIXED_USER_HOME",
        )
    }
    python = [sys.executable, "-I", "-m", "math_cli_app"]

    def run(*args):
        return subprocess.run(
            args,
            cwd=work,
            env={**os.environ, **home},
            check=True,
            timeout=60,
            text=True,
            capture_output=True,
        ).stdout

    def server(*flags):
        params = mcp.StdioServerParameters(
            command=sys.executable,
            args=[*python[1:], "mcp", *flags],
            cwd=str(work),
            env=home,
        )
        return mcp.Client(params, read_timeout_seconds=60)

    async def call(client, name, **arguments):
        reply = await client.call_tool(name, arguments)
        assert not reply.is_error, (name, reply.content)
        return reply.structured_content

    async def exchange():
        async with server("--full-access") as client:
            initial = await call(client, "list_notebooks")
            assert initial["total"] == 1 and initial["notebooks"][0]["name"] == "Garden"
            batch = await call(
                client,
                "calculate_sequence",
                notebook="Garden",
                commands=["def double x = multiply $x 2", "double $width"],
            )
            assert batch["results"][-1]["value"] == 24
            # A client may refresh a connection but cannot create one.
            assert (await client.call_tool("sync_notebooks", {"action": "on"})).is_error
            await asyncio.to_thread(run, *python, "sync", "on", drive)
            await asyncio.to_thread(run, probe, "--sync", drive)
            for _ in range(2):
                await call(client, "sync_notebooks", action="now")
            book = "Garden plans"
            tape = await call(client, "read_history", notebook=book)
            assert tape["total"] == 4 and tape["entries"][0]["result"] == 25
            answer = await call(
                client, "calculate", expression="ans + 1", notebook=book
            )
            assert answer["value"] == 26
            card = await call(
                client,
                "share_calculations",
                notebook=book,
                style="printer",
                selection="bookmarks",
            )
            text = " ".join(ElementTree.fromstring(card["text"]).itertext()).lower()
            assert "width" in text and "double" not in text and "ans +" not in text
        async with server() as scratch:
            assert (
                await scratch.call_tool("read_history", {"notebook": book})
            ).is_error
            assert (
                await scratch.call_tool("calculate", {"expression": "width + 1"})
            ).is_error
            assert (await call(scratch, "calculate", expression="sqrt(144) + 2^3"))[
                "value"
            ] == 20

    run(*python, "--notebook", "Garden", "width = 12")
    asyncio.run(exchange())
    assert "Result: 24" in run(*python, "--notebook", "Garden plans", "double $width")
    run(*python, "sync", "off")
    print(
        "Passed Terminal → MCP → Swift → MCP → Terminal with a temporary folder and scratch isolation"
    )
