import { useEffect,useState } from "react";
import { supabase } from "../lib/supabase";
import { rub } from "../lib/format";
import type { AccountKind } from "../types";
type Position={id:string;symbol:string;side:string;quantity:number;entry_price:number;status:string;opened_at:string};
type Ledger={id:string;operation:string;amount:number;balance_after:number;description:string;created_at:string};
export default function PortfolioPanel({account,onRefresh}:{account:AccountKind;onRefresh:()=>Promise<void>}){
 const [positions,setPositions]=useState<Position[]>([]);const [ledger,setLedger]=useState<Ledger[]>([]);const [error,setError]=useState("");
 async function load(){
  if(!supabase)return;
  const {data:w}=await supabase.from("demo_wallets").select("id").eq("account_kind",account).maybeSingle();
  if(!w)return;
  const [p,l]=await Promise.all([
   supabase.from("demo_positions").select("id,symbol,side,quantity,entry_price,status,opened_at").eq("wallet_id",w.id).order("opened_at",{ascending:false}).limit(100),
   supabase.from("demo_ledger").select("id,operation,amount,balance_after,description,created_at").eq("wallet_id",w.id).order("created_at",{ascending:false}).limit(50)
  ]);
  if(p.error)setError(p.error.message);else setPositions((p.data||[]) as Position[]);
  if(l.error)setError(l.error.message);else setLedger((l.data||[]) as Ledger[]);
 }
 useEffect(()=>{void load()},[account]);
 async function close(id:string){const {error}=await supabase!.rpc("close_demo_position",{p_position_id:id});if(error)setError(error.message);else{setError("Позиция закрыта. Виртуальный номинал возвращён на счёт.");await load();await onRefresh();}}
 return <><div className="page-heading"><div><div className="eyebrow">YOUR ASSETS</div><h1>Портфель</h1><p className="muted">Позиции и история выбранного виртуального счёта.</p></div></div>{error&&<div className="notice">{error}</div>}
 <section className="panel"><div className="panel-head"><h2>Позиции · {account==="main"?"Основной счёт":"БЕТА-счёт"}</h2></div>{positions.length?positions.map(p=><div className="position-row" key={p.id}><div><b>{p.symbol}</b><small>{p.side==="long"?"Покупка / Long":"Продажа / Short"} · {p.quantity}</small></div><b>{rub(Number(p.quantity)*Number(p.entry_price))}</b><span className={`pill ${p.status==="open"?"demo-pill":"neutral"}`}>{p.status==="open"?"Открыта":"Закрыта"}</span>{p.status==="open"&&<button className="text-button" onClick={()=>close(p.id)}>Закрыть</button>}</div>):<div className="empty-state">Позиций пока нет</div>}</section>
 <section className="panel"><div className="panel-head"><h2>История счёта</h2></div>{ledger.length?ledger.map(l=><div className="ledger-row" key={l.id}><div><b>{l.description||l.operation}</b><small>{new Date(l.created_at).toLocaleString("ru-RU")}</small></div><strong className={Number(l.amount)>=0?"positive":"negative"}>{Number(l.amount)>0?"+":""}{rub(Number(l.amount))}</strong><span>{rub(Number(l.balance_after))}</span></div>):<div className="empty-state">История пока пуста</div>}</section></>;
}
