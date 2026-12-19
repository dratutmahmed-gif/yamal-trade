export type AccountKind = "main" | "beta";
export type Profile = {
  id: string;
  display_name: string;
  rank: string;
  prefix: string;
};
export type Wallet = {
  id: string;
  account_kind: AccountKind;
  balance: number;
  updated_at: string;
};
export type MarketAsset = {
  symbol: string;
  name: string;
  price: number;
  change: number;
  category: string;
};
