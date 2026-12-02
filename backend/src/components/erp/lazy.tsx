"use client";
/**
 * v3.10 · Each ERP section downloads only its own code. Before, the single /erp/[org]/[module] route shipped every
 * section's client code (POS, barcode reader, import, reports…) to every page: ~745 KB (≈180 KB gzip) per click.
 * These wrappers are server-rendered as before (same HTML, no flash); only the browser chunk is split per component.
 */
import dynamic from "next/dynamic";

export const NewInvoice = dynamic(() => import("../NewInvoice"));
export const ApiBoard = dynamic(() => import("./ApiBoard").then(m => m.ApiBoard));
export const BookingForm = dynamic(() => import("./BookingSettings").then(m => m.BookingForm));
export const PrintButton = dynamic(() => import("./BookingSettings").then(m => m.PrintButton));
export const BranchesBoard = dynamic(() => import("./BranchesBoard"));
export const BulkPrices = dynamic(() => import("./BulkPrices"));
export const CashBoard = dynamic(() => import("./CashBoard"));
export const ClientsBoard = dynamic(() => import("./ClientsBoard"));
export const BankImport = dynamic(() => import("./GrowthBoards").then(m => m.BankImport));
export const BankMatch = dynamic(() => import("./GrowthBoards").then(m => m.BankMatch));
export const InStoreToggle = dynamic(() => import("./GrowthBoards").then(m => m.InStoreToggle));
export const RecurringActions = dynamic(() => import("./GrowthBoards").then(m => m.RecurringActions));
export const RecurringForm = dynamic(() => import("./GrowthBoards").then(m => m.RecurringForm));
export const RecurringRun = dynamic(() => import("./GrowthBoards").then(m => m.RecurringRun));
export const RegimePicker = dynamic(() => import("./GrowthBoards").then(m => m.RegimePicker));
export const StoreForm = dynamic(() => import("./GrowthBoards").then(m => m.StoreForm));
export const SurveyToggle = dynamic(() => import("./GrowthBoards").then(m => m.SurveyToggle));
export const ImportCenter = dynamic(() => import("./ImportCenter"));
export const UndoImport = dynamic(() => import("./ImportCenter").then(m => m.UndoImport));
export const InventoryCount = dynamic(() => import("./InventoryCount"));
export const FiadosBoard = dynamic(() => import("./LedgerBoards").then(m => m.FiadosBoard));
export const NoticesBoard = dynamic(() => import("./LedgerBoards").then(m => m.NoticesBoard));
export const ExpiryOverview = dynamic(() => import("./LotsAndLosses").then(m => m.ExpiryOverview));
export const ExpiryList = dynamic(() => import("./LotsAndLosses").then(m => m.ExpiryList));
export const RegisterLossButton = dynamic(() => import("./ShrinkLive").then(m => m.RegisterLossButton));
export const MonthLossCard = dynamic(() => import("./ShrinkLive").then(m => m.MonthLossCard));
export const RecentLosses = dynamic(() => import("./ShrinkLive").then(m => m.RecentLosses));
export const LoyaltyBoard = dynamic(() => import("./LoyaltyBoard"));
export const ClaimActions = dynamic(() => import("./MoneyBoards").then(m => m.ClaimActions));
export const CreditLimit = dynamic(() => import("./MoneyBoards").then(m => m.CreditLimit));
export const PayForm = dynamic(() => import("./MoneyBoards").then(m => m.PayForm));
export const RemindButton = dynamic(() => import("./MoneyBoards").then(m => m.RemindButton));
export const ExpenseForm = dynamic(() => import("./OwnerBoards").then(m => m.ExpenseForm));
export const MarkAlertsRead = dynamic(() => import("./OwnerBoards").then(m => m.MarkAlertsRead));
export const RestoreButton = dynamic(() => import("./OwnerBoards").then(m => m.RestoreButton));
export const ScanExpense = dynamic(() => import("./OwnerBoards").then(m => m.ScanExpense));
export const VerifyAudit = dynamic(() => import("./OwnerBoards").then(m => m.VerifyAudit));
export const AgentBoard = dynamic(() => import("./OwnerTools").then(m => m.AgentBoard));
export const OwnerPinForm = dynamic(() => import("./OwnerTools").then(m => m.OwnerPinForm));
export const PaymentsBoard = dynamic(() => import("./PaymentsBoard"));
export const PosBoard = dynamic(() => import("./PosBoard"));
export const ProductBoard = dynamic(() => import("./ProductBoard"));
export const NewProductForm = dynamic(() => import("./ProductForm"));
export const PurchasesBoard = dynamic(() => import("./PurchasesBoard"));
export const QuotesBoard = dynamic(() => import("./QuotesBoard"));
export const ReceiptsBoard = dynamic(() => import("./ReceiptsBoard"));
export const BrandingForm = dynamic(() => import("./SettingsBoards").then(m => m.BrandingForm));
export const BusinessForm = dynamic(() => import("./SettingsBoards").then(m => m.BusinessForm));
export const CancelInvite = dynamic(() => import("./SettingsBoards").then(m => m.CancelInvite));
export const InviteForm = dynamic(() => import("./SettingsBoards").then(m => m.InviteForm));
export const MemberEditor = dynamic(() => import("./SettingsBoards").then(m => m.MemberEditor));
export const PaySettingsForm = dynamic(() => import("./SettingsBoards").then(m => m.PaySettingsForm));
export const SunatForm = dynamic(() => import("./SettingsBoards").then(m => m.SunatForm));
export const ShiftPanel = dynamic(() => import("./ShiftPanel"));
