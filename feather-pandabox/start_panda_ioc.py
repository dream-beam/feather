"""
EPICS Soft IOC launcher for PandABox (192.168.10.180).

Wraps `pandablocks-ioc` with three enhancements:
1. Trims >39-byte `*IDN?` version strings (such as snapshot rootfs git hashes)
   so EPICS `stringIn` record creation does not raise `ValueError: byte string too long`.
2. Shims `os.pathconf` on Windows so HDF5 PCAP records initialize cleanly.
3. Supports configurable `--poll-period` (default 0.01s = 100 Hz, vs upstream 0.1s = 10 Hz)
   so EPICS monitors can resolve 10 Hz modulation waveforms without aliasing, plus
   `--background` mode for launching directly from Jupyter.
"""

import argparse
import asyncio
import logging
import os
import signal
import sys
import threading

if not hasattr(os, "pathconf"):
    def _win_pathconf(_path: str, name: str) -> int:
        return 4096 if name == "PC_PATH_MAX" else 255
    os.pathconf = _win_pathconf  # type: ignore[attr-defined]

import pandablocks_ioc.ioc as pb_ioc
from pandablocks.asyncio import AsyncioClient
from pandablocks_ioc._connection_status import ConnectionStatus, Statuses
from pandablocks_ioc._pvi import Pvi
from pandablocks_ioc._types import trim_string_value
from softioc import asyncio_dispatcher, softioc

_orig_get_panda_versions = pb_ioc.get_panda_versions


def _safe_get_panda_versions(idn_response: str):
    versions = _orig_get_panda_versions(idn_response)
    return {
        k: trim_string_value(v, f"SYSTEM:{k}_VERSION")
        for k, v in versions.items()
    }


pb_ioc.get_panda_versions = _safe_get_panda_versions


async def _create_softioc_fast(
    client: AsyncioClient,
    record_prefix: str,
    connection_status: ConnectionStatus,
    dispatcher: asyncio_dispatcher.AsyncioDispatcher,
    poll_period: float,
):
    await client.connect()
    all_records, all_values_dict, block_info_dict = await pb_ioc.create_records(
        client, dispatcher, record_prefix
    )
    if pb_ioc.create_softioc_task:
        raise RuntimeError("Unexpected state - softioc task already exists")
    pb_ioc.create_softioc_task = asyncio.create_task(
        pb_ioc.update(
            client,
            connection_status,
            all_records,
            poll_period,
            all_values_dict,
            block_info_dict,
        )
    )
    pb_ioc.create_softioc_task.add_done_callback(pb_ioc._when_finished)


def run_ioc(
    host: str,
    prefix: str,
    screens_dir: str | None = None,
    background: bool = False,
    poll_period: float = 0.01,
):
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(message)s",
    )
    if screens_dir:
        Pvi.configure_pvi(screens_dir, clear_bobfiles=False)

    client = AsyncioClient(host)
    dispatcher = asyncio_dispatcher.AsyncioDispatcher()
    connection_status = ConnectionStatus(prefix)
    connection_status.set_status(Statuses.CONNECTING)

    try:
        logging.info(
            "Connecting to PandABox at %s and building '%s:*' EPICS PVs (poll=%.3fs)...",
            host,
            prefix,
            poll_period,
        )
        asyncio.run_coroutine_threadsafe(
            _create_softioc_fast(client, prefix, connection_status, dispatcher, poll_period),
            dispatcher.loop,
        ).result()
        connection_status.set_status(Statuses.CONNECTED)
        logging.info("EPICS Soft IOC '%s:' is LIVE and connected to %s!", prefix, host)

        if background or not sys.stdin or not sys.stdin.isatty():
            stop_event = threading.Event()
            signal.signal(signal.SIGINT, lambda *_: stop_event.set())
            signal.signal(signal.SIGTERM, lambda *_: stop_event.set())
            while not stop_event.is_set():
                stop_event.wait(timeout=0.5)
        else:
            softioc.interactive_ioc(globals())
    finally:
        if client.is_connected():
            asyncio.run_coroutine_threadsafe(client.close(), dispatcher.loop).result()
        logging.info("PandABox EPICS Soft IOC stopped cleanly.")


def main():
    parser = argparse.ArgumentParser(description="Start EPICS Soft IOC for PandABox")
    parser.add_argument("--host", default="192.168.10.180", help="PandABox IP or hostname")
    parser.add_argument("--prefix", default="PANDA", help="EPICS PV prefix (without trailing colon)")
    parser.add_argument("--poll-period", type=float, default=0.01, help="Poll period in seconds (default 0.01 = 100 Hz)")
    parser.add_argument("--screens-dir", default=None, help="Optional directory for Phoebus .bob screens")
    parser.add_argument("--background", action="store_true", help="Run without interactive prompt")
    args = parser.parse_args()
    run_ioc(args.host, args.prefix, args.screens_dir, args.background, args.poll_period)


if __name__ == "__main__":
    main()
