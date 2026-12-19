import { useState } from "react";
import type { FormEvent } from "react";
import { Gift } from "lucide-react";
import { supabase } from "../lib/supabase";
import type { AccountKind } from "../types";
export default function Promotions({account,onRefresh}:{account:AccountKind;onRefresh:()=>Promise<void>}){
 const [code,setCode]=useState("");const [busy,setBusy]=useState(false);const [msg,setMsg]=useState("");
 async function redeem(e:FormEvent){e.preventDefault();if(!supabase||busy)return;setBusy(true);setMsg("");try{const {data,error}=await supabase.rpc("redeem_demo_promo",{p_code:code.trim(),p_account_kind:account});if(error)setMsg(error.message);else{setMsg(`Промокод активирован. Начислено ${Number(data.reward).toLocaleString("ru-RU")} виртуальных ₽.`);setCode("");await onRefresh();}}catch{setMsg("Не удалось проверить промокод. Проверь подключение.");}finally{setBusy(false);}}
 return <><div className="page-heading"><div><div className="eyebrow">REWARDS</div><h1>Промокоды</h1><p className="muted">Награды зачисляются только на виртуальный счёт.</p></div></div><section className="panel promo-panel"><div className="placeholder-icon"><Gift/></div><h2>Активировать промокод</h2><p className="muted">Выбранный счёт: {account==="main"?"Основной":"БЕТА"}</p><form className="promo-form" onSubmit={redeem}><input value={code} onChange={e=>setCode(e.target.value.toUpperCase())} maxLength={32} placeholder="ВВЕДИТЕ КОД"/><button className="primary" disabled={busy||!code.trim()}>{busy?"Проверка…":"Активировать"}</button></form>{msg&&<div className="notice">{msg}</div>}</section></>;
}
