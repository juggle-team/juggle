#!/usr/bin/python3
"""One-chat entry point for isolated widget trials."""
import sys
from cursor_hook import main


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1]:
        main(port=47824, only_chat=sys.argv[1])
    else:
        print("{}")
