"""FastMCP entrypoint for mcp-literature (CB-PLAN-MULTI-LEVEL-CONJECTURE-PILOT-074).

Wraps the core Zero-PHI literature tools from server.py with FastMCP so any
MCP-compatible client (Claude, Antigravity, LangGraph, cb-svc-ai) can connect
over stdio or SSE/streamable HTTP.

Run:
    fastmcp run fastmcp_server.py
"""

from __future__ import annotations

from typing import Any

from fastmcp import FastMCP

from server import (
    fetch_abstract_details as _fetch_abstract_details,
    search_pubmed_europepmc as _search_pubmed_europepmc,
)

mcp = FastMCP("mcp-literature")


@mcp.tool()
def search_pubmed_europepmc(query: str, max_results: int = 5) -> dict[str, Any]:
    """Search PubMed and EuropePMC with automatic Zero-PHI query scrubbing."""
    return _search_pubmed_europepmc(query=query, max_results=max_results)


@mcp.tool()
def fetch_abstract_details(pmid: str) -> dict[str, Any]:
    """Fetch structured abstract metadata and pathway context by PMID (Zero-PHI)."""
    return _fetch_abstract_details(pmid=pmid)


if __name__ == "__main__":
    mcp.run()
