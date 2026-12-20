#!/usr/bin/env python3
"""Inspect an OwlLuna-exported PDF independently of PDFKit, using PyMuPDF.

Use one-based page numbers in output order, so a partial export of pages
2–3 should require --goto 1:2 when page 2 in the notebook links to page 3.
"""
import argparse
from urllib.parse import urlparse

import fitz

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("file")
parser.add_argument("--goto", action="append", default=[], metavar="SOURCE:DESTINATION")
parser.add_argument("--uri", action="append", default=[])
parser.add_argument("--page-count", type=int)
args = parser.parse_args()

with fitz.open(args.file) as pdf:
    if args.page_count is not None:
        assert len(pdf) == args.page_count, (len(pdf), args.page_count)
    found_jumps, found_uris = set(), set()
    for page in pdf:
        page_rect = page.rect + (-1, -1, 1, 1)
        for link in page.get_links():
            assert page_rect.contains(link["from"]) and not link["from"].is_empty, link
            if link["kind"] == fitz.LINK_GOTO:
                assert 0 <= link["page"] < len(pdf), link
                found_jumps.add((page.number + 1, link["page"] + 1))
            elif link["kind"] == fitz.LINK_URI:
                url = urlparse(link["uri"])
                assert url.scheme in ("http", "https") and url.hostname and not url.hostname.endswith(".invalid"), link
                found_uris.add(link["uri"])
    for expected in args.goto:
        assert tuple(map(int, expected.split(":"))) in found_jumps, (expected, found_jumps)
    for expected in args.uri:
        assert expected in found_uris, (expected, found_uris)
    print(f"PASS: {len(pdf)} pages, {len(found_jumps)} page-pair destinations, {len(found_uris)} web destinations.")
