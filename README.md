# Stock Bar

A macOS menu bar app that shows one stock quote in the menu bar and a short watchlist when you click it.

<img src="docs/screenshot.png" alt="Stock Bar's NVDA quote and price line above its watchlist of four symbols" width="380">

The line runs from the pre-market open to the after-hours close, so its length shows the time of day. Pre-market and after-hours trading is fainter.

Outside regular hours, Stock Bar shows the latest pre-market or after-hours trade and its move from the last close, marked with an asterisk (`NVDA*`). "Below high" compares the price with its 52-week high.

## Install

Requires macOS 15 or later and Swift 6 (Xcode or the Command Line Tools).

```sh
./bundle.sh
```

This builds the app, installs it to `/Applications`, and opens it.

## Use

| Action | Result |
| --- | --- |
| Click the menu bar item | Show the watchlist |
| Drag a row | Reorder the list |
| Right-click a row | Search Google, Show in Menu Bar, Remove |
| Command-R in the watchlist | Refresh |
| Right-click the menu bar item | Refresh, Open at Login, Quit |

To add symbols, quit Stock Bar and set the whole list with Yahoo Finance symbols, such as `^GSPC` for the S&P 500 or `BTC-USD` for Bitcoin:

```sh
defaults write local.StockBar symbols -array '^GSPC' SCHD SCHG NVDA
```

## Data

Quotes come from Yahoo Finance's unofficial chart endpoint, which needs no API key but could stop working at any time.

- Quotes can be delayed, often by 15 minutes, depending on the exchange.
- Stock Bar fetches every minute while a market in your list is trading, and every 15 minutes otherwise. If Yahoo rate-limits it, it waits 5 minutes.
- Out-of-date numbers show as dashes.
- Overnight trading (8 PM to 4 AM ET) isn't shown.

## Test

```sh
swift test
```
