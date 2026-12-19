import { useState } from "react";
import { ArrowDownLeft, ArrowUpRight } from "lucide-react";
import { supabase } from "../lib/supabase";
import { assets } from "../data/market";
import { rub } from "../lib/format";
import type { AccountKind } from "../types";

export default function TradingDesk({account,onRefresh}:{account:AccountKind;onRefresh:()=>Promise<void>}) {
  const [symbol,setSymbol]=useState(assets[0].symbol);
  const [side,setSide]=useState<"buy"|"sell">("buy");
  const [quantity,setQuantity]=useState("1");
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState("");
  const asset=assets.find(a=>a.symbol===symbol)!;
  async function submit(){
    if(!supabase)return;
    const qty=Number(quantity);
    if(!Number.isFinite(qty)||qty<=0){setMessage("Укажи корректное количество.");return;}
    setBusy(true);setMessage("");
    try {
      const {error}=await supabase.rpc("place_demo_order",{p_account_kind:account,p_symbol:symbol,p_side:side,p_quantity:qty,p_price:asset.price});
      if(error)setMessage(error.message);
      else {setMessage("Учебная операция выполнена.");await onRefresh();}
    } catch {
      setMessage("Не удалось выполнить операцию. Проверь подключение и повтори попытку.");
    } finally { setBusy(false); }
  }
  return <section className="panel trade-panel">
    <div className="panel-head"><div><div className="eyebrow">PAPER TRADING</div><h2>Учебная операция</h2></div><span className="pill neutral">Без реальных денег</span></div>
    <div className="trade-form">
      <label>Инструмент<select value={symbol} onChange={e=>setSymbol(e.target.value)}>{assets.map(a=><option key={a.symbol} value={a.symbol}>{a.symbol} — {a.name}</option>)}</select></label>
      <label>Количество<input type="number" min="0.000001" step="any" value={quantity} onChange={e=>setQuantity(e.target.value)}/></label>
      <div className="trade-price"><span>Учебная синтетическая цена</span><b>{rub(asset.price)}</b></div>
      <div className="side-buttons"><button className={side==="buy"?"buy active":"buy"} onClick={()=>setSide("buy")}><ArrowUpRight size={15}/> Купить</button><button className={side==="sell"?"sell active":"sell"} onClick={()=>setSide("sell")}><ArrowDownLeft size={15}/> Short</button></div>
      <button className="primary" onClick={submit} disabled={busy}>{busy?"Выполняется…":"Подтвердить учебную операцию"}</button>
    </div>
    {message&&<div className="notice">{message}</div>}
    <p className="muted trade-disclaimer">Покупка и Short — упрощённая учебная симуляция с виртуальным резервированием номинала. Реального исполнения, P/L и подключения к бирже нет.</p>
  </section>;
}
