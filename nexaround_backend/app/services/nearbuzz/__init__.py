"""NearBuzz: events and food offers near the explorer (see app/models/nearbuzz.py).

config   switch, caps, keys
areas    which areas and explorers are active (Redis)
web      finding pages (Tavily) and reading them (robots.txt, politeness)
extract  facts from a page: schema.org markup first, else Gemini Flash-Lite
locate   town-first placing of each item
store    saving a page's items
serve    what one explorer sees
runner   the worker loop: discovery, daily re-reads, the morning push
"""
