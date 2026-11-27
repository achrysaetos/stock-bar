# Stock Bar

Stock Bar is a macOS menu bar app that shows one quote in the menu bar and a short watchlist in a popover. The menu bar item stacks the label, the price, and the percent change in a column, next to the day's price line in green or red. During regular hours the price and percent change are the day's, against the previous close. Outside regular hours the item shows the latest pre-market or after-hours trade and its move from the last regular close instead, with an asterisk after the symbol (`NVDA*`) so that move isn't read as the day's change. The line shows which session the trade is from. It keeps the last after-hours trade overnight, until pre-market trading starts. The line runs left to right across the trading day, from the pre-market open to the after-hours close (4:00 AM to 8:00 PM ET for US stocks), so how far it reaches shows the time of day. Pre-market and after-hours trades show as fainter stretches, and their move counts toward the next session's change rather than today's. Each stretch of the line takes the color of its own number: the after-hours tail follows the after-hours move from the close, the pre-market stretch before the open follows the pre-market move, and the rest follows the day's change.

In the watchlist, each row's caption shows how far the price is below its high over the past year, such as "8.4% below high". Outside regular hours the row shows the latest trade the same way the menu bar does, and the caption measures from that trade.

Click the item to open the watchlist. Each row shows the day's line, the price, and the percent change. Click a row to search Google for its quote. Drag rows to reorder them. Right-click a row to show it in the menu bar or to remove it. Press Command-R or the footer's refresh button to fetch now. Right-click or Control-click the menu bar item for Refresh, Open at Login, and Quit Stock Bar.

## Requirements

- macOS 15 or later
- Swift 6 (Xcode or the Command Line Tools)

## Build and run

```sh
swift test
./bundle.sh
```

`bundle.sh` builds a release binary, wraps it in `build/StockBar.app`, signs it ad hoc, copies it to `/Applications`, and opens it. It quits a running copy first.

## Settings

Stock Bar stores its settings in the `local.StockBar` defaults domain. The popover can reorder, remove, and pin symbols. To add a symbol, set the list with `defaults` while the app is not running:

```sh
defaults write local.StockBar symbols -array '^GSPC' SCHD SCHG NVDA
defaults write local.StockBar pinned '^GSPC'
```

- `symbols`: the watchlist in display order. The default is `^GSPC`, `SCHD`, `SCHG`, `NVDA`.
- `pinned`: the symbol shown in the menu bar. It must be in `symbols`. If it is not, or is unset, Stock Bar shows the first symbol.

Use Yahoo Finance symbols: `^GSPC` for the S&P 500, `BTC-USD` for Bitcoin, `BRK-B` for Berkshire Hathaway class B.

## Data source

Stock Bar reads the unofficial Yahoo Finance chart endpoint (`query1.finance.yahoo.com/v8/finance/chart`). It has no API key, no published terms for this use, and no guarantee that it keeps working.

- Quotes can be delayed. Yahoo sets the delay per exchange, often 15 minutes.
- Stock Bar fetches every symbol once a minute while any market in the list is trading, pre-market and after-hours included, and every 15 minutes when all are closed, or sooner when a market opens before then.
- After a network or server error, Stock Bar tries again in a minute. If Yahoo answers with HTTP 429 (rate limited), it keeps the last numbers and waits 5 minutes, and Refresh does nothing until then.
- Numbers that are out of date show as dashes (—) in the menu bar and the watchlist, while the line stays. A quote is out of date when its last successful fetch is over 6 minutes old while its market trades, or over 20 minutes old otherwise, as after the Mac has been offline.
- The market counts as open while the current time is inside Yahoo's regular trading period for that symbol, and as pre-market or after hours inside its extended periods. Holidays and early closes follow whatever Yahoo reports. Indexes such as `^GSPC` have no pre-market or after-hours trading. Crypto and other around-the-clock markets never count as closed.
- Overnight, Yahoo reports the next trading day's hours while still returning the last day's prices. Stock Bar places and labels each price by the day it is from, so the last day's line and after-hours trade stay until the new day's data arrives.
- Mutual funds price once a day, so their rows have no line.
