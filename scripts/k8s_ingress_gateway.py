#!/usr/bin/env python3
import asyncio
import sys

TARGET_HOST = "127.0.0.1"
TARGET_PORT = 80
LISTEN_PORT = 8081

async def forward(src_reader, dst_writer):
    try:
        while True:
            data = await src_reader.read(65536)
            if not data:
                break
            dst_writer.write(data)
            await dst_writer.drain()
    except Exception:
        pass
    finally:
        try:
            dst_writer.close()
            await dst_writer.wait_closed()
        except Exception:
            pass

async def handle_connection(client_reader, client_writer):
    try:
        remote_reader, remote_writer = await asyncio.open_connection(TARGET_HOST, TARGET_PORT)
        await asyncio.gather(
            forward(client_reader, remote_writer),
            forward(remote_reader, client_writer)
        )
    except Exception as e:
        pass
    finally:
        try:
            client_writer.close()
            await client_writer.wait_closed()
        except Exception:
            pass

async def main():
    server = await asyncio.start_server(handle_connection, "0.0.0.0", LISTEN_PORT)
    print(f"[ColabBio Ingress Gateway] 🚀 Bridging Tailscale Funnel (:8081) -> Kubernetes NGINX Ingress (:{TARGET_PORT})")
    async with server:
        await server.serve_forever()

if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
