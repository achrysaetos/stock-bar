# Stock Bar

Stock Bar is a macOS menu bar app that shows one quote in the menu bar and a short watchlist in a popover. The menu bar item stacks the label, the price, and the percent change since the previous close in a column, next to the day's price line in green or red. Outside regular hours the price is the latest pre-market or after-hours trade, and those stretches of the line are drawn fainter. In the watchlist, a row's caption shows the pre-market or after-hours move on its own.

Click the item to open the watchlist. Each row shows the day's line, the price, and the percent change. Drag rows to reorder them. Right-click a row to show it in the menu bar or to remove it. Type a symbol in the field at the bottom and press Return to add it. Stock Bar adds the symbol only after Yahoo Finance returns a quote for it. Right-click the menu bar item for Refresh, Open at Login, and Quit.

## Requirements

- macOS 14 or later
- Swift 6 (Xcode or the Command Line Tools)

## Build and run

```sh
swift test
./bundle.sh
```

`bundle.sh` builds a release binary, wraps it in `build/StockBar.app`, signs it ad hoc, copies it to `/Applications`, and opens it. It quits a running copy first.

## Settings

Stock Bar stores its settings in the `local.StockBar` defaults domain. You can change the watchlist and the menu bar symbol in the popover, or set them with `defaults` while the app is not running:

```sh
defaults write local.StockBar symbols -array '^GSPC' SCHD SCHG NVDA
defaults write local.StockBar pinned '^GSPC'
```

- `symbols`: the watchlist in display order. The default is `^GSPC`, `SCHD`, `SCHG`, `NVDA`.
- `pinned`: the symbol shown in the menu bar. It must be in `symbols`. If it is not, Stock Bar shows the first symbol.

Use Yahoo Finance symbols: `^GSPC` for the S&P 500, `BTC-USD` for Bitcoin, `BRK-B` for Berkshire Hathaway class B.

## Data source

Stock Bar reads the unofficial Yahoo Finance chart endpoint (`query1.finance.yahoo.com/v8/finance/chart`). It has no API key, no published terms for this use, and no guarantee that it keeps working.

- Quotes can be delayed. Yahoo sets the delay per exchange, often 15 minutes.
- Stock Bar fetches every symbol once a minute while any market in the list is trading, pre-market and after-hours included, and every 15 minutes when all are closed.
- If Yahoo answers with HTTP 429 (rate limited), Stock Bar keeps the last numbers and waits 5 minutes.
- The market counts as open while the current time is inside Yahoo's regular trading period for that symbol, and as pre-market or after hours inside its extended periods. Holidays and early closes follow whatever Yahoo reports. Indexes such as `^GSPC` have no pre-market or after-hours trading.
- Mutual funds price once a day, so their rows have no line.
