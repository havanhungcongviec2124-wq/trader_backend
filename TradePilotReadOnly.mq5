#property strict
#property version   "1.00"
#property description "Read-only MT5 snapshot bridge for TradePilot."

input string InpApiBaseUrl = "http://127.0.0.1:8000";
input string InpPushToken = "";
input int InpTimerSeconds = 3;

string JsonEscape(const string value)
{
   string escaped = "";
   for(int i = 0; i < StringLen(value); i++)
   {
      ushort ch = StringGetCharacter(value, i);
      if(ch == '\\' || ch == '"')
         escaped += "\\" + ShortToString(ch);
      else if(ch == '\n')
         escaped += "\\n";
      else if(ch == '\r')
         escaped += "\\r";
      else if(ch == '\t')
         escaped += "\\t";
      else
         escaped += ShortToString(ch);
   }
   return escaped;
}

string JsonNumber(const double value, const int digits = 8)
{
   return DoubleToString(value, digits);
}

string JsonString(const string value)
{
   return "\"" + JsonEscape(value) + "\"";
}

datetime BrokerToUtc(const datetime broker_time)
{
   return broker_time - (TimeCurrent() - TimeGMT());
}

string IsoUtc(const datetime value)
{
   MqlDateTime parts;
   TimeToStruct(value, parts);
   return StringFormat("%04d-%02d-%02dT%02d:%02d:%02dZ",
                       parts.year, parts.mon, parts.day,
                       parts.hour, parts.min, parts.sec);
}

string UtcNow()
{
   return IsoUtc(TimeGMT());
}

ENUM_TIMEFRAMES ParseTimeframe(const string value)
{
   if(value == "M1") return PERIOD_M1;
   if(value == "M5") return PERIOD_M5;
   if(value == "M15") return PERIOD_M15;
   if(value == "M30") return PERIOD_M30;
   if(value == "H4") return PERIOD_H4;
   if(value == "D1") return PERIOD_D1;
   return PERIOD_H1;
}

string TimeframeLabel(const ENUM_TIMEFRAMES timeframe)
{
   if(timeframe == PERIOD_M1) return "M1";
   if(timeframe == PERIOD_M5) return "M5";
   if(timeframe == PERIOD_M15) return "M15";
   if(timeframe == PERIOD_M30) return "M30";
   if(timeframe == PERIOD_H4) return "H4";
   if(timeframe == PERIOD_D1) return "D1";
   return "H1";
}

string BuildQuote(const string symbol)
{
   SymbolSelect(symbol, true);
   MqlTick tick;
   bool has_tick = SymbolInfoTick(symbol, tick);
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   MqlRates day_rates[];
   int day_count = CopyRates(symbol, PERIOD_D1, 0, 1, day_rates);
   double day_open = day_count > 0 ? day_rates[0].open : 0.0;
   double day_high = day_count > 0 ? day_rates[0].high : 0.0;
   double day_low = day_count > 0 ? day_rates[0].low : 0.0;
   double bid = has_tick ? tick.bid : 0.0;
   double ask = has_tick ? tick.ask : 0.0;
   double spread = point > 0.0 && has_tick ? (ask - bid) / point : 0.0;
   double change_pct = day_open > 0.0 && has_tick ? ((bid / day_open) - 1.0) * 100.0 : 0.0;
   string quote_time = has_tick ? IsoUtc(BrokerToUtc(tick.time)) : UtcNow();
   string description = SymbolInfoString(symbol, SYMBOL_DESCRIPTION);

   return "{\"symbol\":" + JsonString(symbol)
      + ",\"available\":" + (has_tick ? "true" : "false")
      + ",\"error\":" + JsonString(has_tick ? "" : "No quote available for this symbol.")
      + ",\"digits\":" + IntegerToString(digits)
      + ",\"bid\":" + JsonNumber(bid, digits)
      + ",\"ask\":" + JsonNumber(ask, digits)
      + ",\"spread_points\":" + JsonNumber(spread, 2)
      + ",\"day_open\":" + JsonNumber(day_open, digits)
      + ",\"day_high\":" + JsonNumber(day_high, digits)
      + ",\"day_low\":" + JsonNumber(day_low, digits)
      + ",\"change_pct\":" + JsonNumber(change_pct, 4)
      + ",\"description\":" + JsonString(description)
      + ",\"time\":" + JsonString(quote_time) + "}";
}

string BuildChart(const string symbol, const int timeframe, int &digits_out)
{
   SymbolSelect(symbol, true);
   digits_out = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   MqlRates rates[];
   int copied = CopyRates(symbol, (ENUM_TIMEFRAMES)timeframe, 0, 60, rates);
   if(copied <= 0)
      return "{\"symbol\":" + JsonString(symbol)
         + ",\"timeframe\":" + JsonString(TimeframeLabel((ENUM_TIMEFRAMES)timeframe))
         + ",\"digits\":" + IntegerToString(digits_out)
         + ",\"available\":false,\"candles\":[]}";

   string candles = "[";
   for(int i = 0; i < copied; i++)
   {
      if(i > 0) candles += ",";
      candles += "{\"time\":" + JsonString(IsoUtc(BrokerToUtc(rates[i].time)))
         + ",\"open\":" + JsonNumber(rates[i].open, digits_out)
         + ",\"high\":" + JsonNumber(rates[i].high, digits_out)
         + ",\"low\":" + JsonNumber(rates[i].low, digits_out)
         + ",\"close\":" + JsonNumber(rates[i].close, digits_out)
         + ",\"volume\":" + IntegerToString((long)rates[i].tick_volume) + "}";
   }
   candles += "]";

   return "{\"symbol\":" + JsonString(symbol)
      + ",\"timeframe\":" + JsonString(TimeframeLabel((ENUM_TIMEFRAMES)timeframe))
      + ",\"digits\":" + IntegerToString(digits_out)
      + ",\"available\":true,\"candles\":" + candles + "}";
}

string BuildPositions()
{
   string positions = "[";
   bool first = true;
   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;

      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      string side = type == POSITION_TYPE_BUY ? "BUY" : "SELL";
      string symbol = PositionGetString(POSITION_SYMBOL);
      int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
      if(!first) positions += ",";
      first = false;
      positions += "{\"ticket\":" + IntegerToString((long)ticket)
         + ",\"symbol\":" + JsonString(symbol)
         + ",\"side\":" + JsonString(side)
         + ",\"volume\":" + JsonNumber(PositionGetDouble(POSITION_VOLUME), 2)
         + ",\"price_open\":" + JsonNumber(PositionGetDouble(POSITION_PRICE_OPEN), digits)
         + ",\"price_current\":" + JsonNumber(PositionGetDouble(POSITION_PRICE_CURRENT), digits)
         + ",\"sl\":" + JsonNumber(PositionGetDouble(POSITION_SL), digits)
         + ",\"tp\":" + JsonNumber(PositionGetDouble(POSITION_TP), digits)
         + ",\"digits\":" + IntegerToString(digits)
         + ",\"profit\":" + JsonNumber(PositionGetDouble(POSITION_PROFIT), 2)
         + ",\"swap\":" + JsonNumber(PositionGetDouble(POSITION_SWAP), 2)
         + ",\"time\":" + JsonString(IsoUtc(BrokerToUtc((datetime)PositionGetInteger(POSITION_TIME))))
         + "}";
   }
   return positions + "]";
}

bool IsClosingDeal(const ulong ticket)
{
   ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
   return entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT;
}

double DealNet(const ulong ticket)
{
   return HistoryDealGetDouble(ticket, DEAL_PROFIT)
      + HistoryDealGetDouble(ticket, DEAL_COMMISSION)
      + HistoryDealGetDouble(ticket, DEAL_SWAP)
      + HistoryDealGetDouble(ticket, DEAL_FEE);
}

void BuildHistory(double &daily_pnl, string &history_json, string &deals_json)
{
   datetime now_server = TimeCurrent();
   datetime now_utc = TimeGMT();
   MqlDateTime today_parts;
   TimeToStruct(now_utc, today_parts);
   today_parts.hour = 0;
   today_parts.min = 0;
   today_parts.sec = 0;
   datetime today_start_utc = StructToTime(today_parts);
   datetime first_day_utc = today_start_utc - 6 * 86400;
   double totals[7];
   ArrayInitialize(totals, 0.0);
   HistorySelect(now_server - 8 * 86400, now_server);

   int total_deals = HistoryDealsTotal();
   for(int i = 0; i < total_deals; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0 || !IsClosingDeal(ticket)) continue;
      datetime deal_utc = BrokerToUtc((datetime)HistoryDealGetInteger(ticket, DEAL_TIME));
      int day_index = (int)((deal_utc - first_day_utc) / 86400);
      if(day_index >= 0 && day_index < 7)
         totals[day_index] += DealNet(ticket);
   }

   daily_pnl = totals[6];
   history_json = "[";
   double cumulative = 0.0;
   for(int day = 0; day < 7; day++)
   {
      if(day > 0) history_json += ",";
      cumulative += totals[day];
      datetime date = first_day_utc + day * 86400;
      MqlDateTime parts;
      TimeToStruct(date, parts);
      string day_text = StringFormat("%04d-%02d-%02d", parts.year, parts.mon, parts.day);
      history_json += "{\"date\":" + JsonString(day_text)
         + ",\"daily_pnl\":" + JsonNumber(totals[day], 2)
         + ",\"cumulative_pnl\":" + JsonNumber(cumulative, 2) + "}";
   }
   history_json += "]";

   deals_json = "[";
   bool first = true;
   int emitted = 0;
   for(int i = total_deals - 1; i >= 0 && emitted < 100; i--)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0 || !IsClosingDeal(ticket)) continue;
      ENUM_DEAL_TYPE type = (ENUM_DEAL_TYPE)HistoryDealGetInteger(ticket, DEAL_TYPE);
      if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL) continue;

      string side = type == DEAL_TYPE_BUY ? "BUY" : "SELL";
      string symbol = HistoryDealGetString(ticket, DEAL_SYMBOL);
      int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
      if(!first) deals_json += ",";
      first = false;
      emitted++;
      deals_json += "{\"ticket\":" + IntegerToString((long)ticket)
         + ",\"symbol\":" + JsonString(symbol)
         + ",\"side\":" + JsonString(side)
         + ",\"volume\":" + JsonNumber(HistoryDealGetDouble(ticket, DEAL_VOLUME), 2)
         + ",\"price\":" + JsonNumber(HistoryDealGetDouble(ticket, DEAL_PRICE), digits)
         + ",\"profit\":" + JsonNumber(DealNet(ticket), 2)
         + ",\"time\":" + JsonString(IsoUtc(BrokerToUtc((datetime)HistoryDealGetInteger(ticket, DEAL_TIME))))
         + ",\"status\":\"CLOSED\"}";
   }
   deals_json += "]";
}

bool FetchDashboardConfig(string &chart_symbol, string &timeframe, string &symbols[])
{
   string headers = "Authorization: Bearer " + InpPushToken + "\r\n";
   string response_headers;
   char request[];
   char result[];
   int status = WebRequest("GET", InpApiBaseUrl + "/api/mt5/ea-config",
                           headers, 5000, request, result, response_headers);
   if(status < 200 || status >= 300)
   {
      Print("TradePilot: settings request failed. HTTP status: ", status,
            ". Check the API URL, push token, and MT5 WebRequest allowlist.");
      return false;
   }

   string body = CharArrayToString(result, 0, -1, CP_UTF8);
   string fields[];
   if(StringSplit(body, StringGetCharacter("|", 0), fields) != 3)
   {
      Print("TradePilot: received invalid dashboard settings.");
      return false;
   }

   chart_symbol = fields[0];
   timeframe = fields[1];
   StringSplit(fields[2], StringGetCharacter(",", 0), symbols);
   if(ArraySize(symbols) == 0)
   {
      Print("TradePilot: dashboard has no symbols to watch.");
      return false;
   }
   return true;
}

string BuildSnapshot(const string chart_symbol, const string timeframe_name, string &symbols[])
{
   string account_mode = (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_REAL)
      ? "real" : "demo";
   int timeframe = (int)ParseTimeframe(timeframe_name);
   string quote_json = "[";
   bool first_quote = true;
   int chart_digits = 5;

   for(int i = 0; i < ArraySize(symbols) + 1; i++)
   {
      string current_symbol = i < ArraySize(symbols) ? symbols[i] : chart_symbol;
      bool duplicate = false;
      for(int j = 0; j < i; j++)
      {
         string previous = j < ArraySize(symbols) ? symbols[j] : chart_symbol;
         if(previous == current_symbol) duplicate = true;
      }
      if(duplicate) continue;

      if(!first_quote) quote_json += ",";
      first_quote = false;
      quote_json += BuildQuote(current_symbol);
   }
   quote_json += "]";

   string chart_json = BuildChart(chart_symbol, timeframe, chart_digits);
   double daily_pnl = 0.0;
   string history_json;
   string deals_json;
   BuildHistory(daily_pnl, history_json, deals_json);

   string account_json = "{\"login\":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))
      + ",\"name\":" + JsonString(AccountInfoString(ACCOUNT_NAME))
      + ",\"company\":" + JsonString(AccountInfoString(ACCOUNT_COMPANY))
      + ",\"server\":" + JsonString(AccountInfoString(ACCOUNT_SERVER))
      + ",\"currency\":" + JsonString(AccountInfoString(ACCOUNT_CURRENCY))
      + ",\"mode\":" + JsonString(account_mode)
      + ",\"balance\":" + JsonNumber(AccountInfoDouble(ACCOUNT_BALANCE), 2)
      + ",\"equity\":" + JsonNumber(AccountInfoDouble(ACCOUNT_EQUITY), 2)
      + ",\"profit\":" + JsonNumber(AccountInfoDouble(ACCOUNT_PROFIT), 2)
      + ",\"margin\":" + JsonNumber(AccountInfoDouble(ACCOUNT_MARGIN), 2)
      + ",\"margin_free\":" + JsonNumber(AccountInfoDouble(ACCOUNT_MARGIN_FREE), 2)
      + ",\"margin_level\":" + JsonNumber(AccountInfoDouble(ACCOUNT_MARGIN_LEVEL), 2)
      + ",\"leverage\":" + IntegerToString(AccountInfoInteger(ACCOUNT_LEVERAGE))
      + ",\"trade_allowed\":" + ((TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && MQLInfoInteger(MQL_TRADE_ALLOWED)) ? "true" : "false")
      + "}";

   return "{\"mode\":" + JsonString(account_mode)
      + ",\"account\":" + account_json
      + ",\"positions\":" + BuildPositions()
      + ",\"quotes\":" + quote_json
      + ",\"chart\":" + chart_json
      + ",\"daily_pnl\":" + JsonNumber(daily_pnl, 2)
      + ",\"history\":" + history_json
      + ",\"deals\":" + deals_json
      + ",\"updated_at\":" + JsonString(UtcNow()) + "}";
}

bool PushSnapshot(const string body)
{
   char data[];
   int size = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
   if(size > 0) ArrayResize(data, size - 1);
   string headers = "Authorization: Bearer " + InpPushToken + "\r\n"
      + "Content-Type: application/json\r\n";
   string response_headers;
   char result[];
   int status = WebRequest("POST", InpApiBaseUrl + "/api/mt5/push",
                           headers, 5000, data, result, response_headers);
   if(status < 200 || status >= 300)
   {
      Print("TradePilot: snapshot upload failed. HTTP status: ", status,
            ". Check the API URL, push token, and MT5 WebRequest allowlist.");
      return false;
   }
   return true;
}

void OnTimer()
{
   if(StringLen(InpPushToken) < 32)
   {
      Print("TradePilot: set InpPushToken to the private MT5_PUSH_TOKEN.");
      return;
   }

   string chart_symbol;
   string timeframe_name;
   string symbols[];
   if(!FetchDashboardConfig(chart_symbol, timeframe_name, symbols))
      return;

   string snapshot = BuildSnapshot(chart_symbol, timeframe_name, symbols);
   PushSnapshot(snapshot);
}

int OnInit()
{
   if(InpTimerSeconds < 1)
   {
      Print("TradePilot: InpTimerSeconds must be at least 1.");
      return INIT_PARAMETERS_INCORRECT;
   }
   EventSetTimer(InpTimerSeconds);
   Print("TradePilot read-only bridge started. No orders will be sent.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
}

void OnTick()
{
}
