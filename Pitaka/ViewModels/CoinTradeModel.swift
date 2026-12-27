import Foundation
import Observation

/// Buy, sell and coin-to-coin conversion entry.
@MainActor
@Observable
final class CoinTradeModel {
    enum Mode: String, CaseIterable, Identifiable {
        case buy = "Buy", sell = "Sell", convert = "Convert"
        var id: String { rawValue }
    }

    var mode: Mode { didSet { feeCurrency = mode == .convert ? .token : .base } }
    let asset: AssetHolding
    var toAsset: AssetHolding?
    var amountText = ""
    var quantityText = ""
    var toQuantityText = ""
    var valueUSDText = ""
    var rateText: String
    var feeText = ""
    var feeCurrency: FeeCurrency
    var account: Account?
    var date = Date.now
    var note = ""
    var errorMessage: String?
    private let marketRate: Decimal?

    /// A sample rate is never offered as the rate someone paid.
    init(mode: Mode, asset: AssetHolding, fx: FXQuote?) {
        self.mode = mode
        self.asset = asset
        feeCurrency = mode == .convert ? .token : .base
        marketRate = fx?.publishedRate
        rateText = marketRate.map(Format.editable) ?? ""
    }

    var amount: Decimal { Format.parse(amountText) ?? 0 }
    var quantity: Decimal { Format.parse(quantityText) ?? 0 }
    var toQuantity: Decimal { Format.parse(toQuantityText) ?? 0 }
    var rate: Decimal { Format.parse(rateText) ?? 0 }
    var fee: Decimal { Format.parse(feeText) ?? 0 }
    var hasInput: Bool { [amountText, quantityText, toQuantityText, valueUSDText, feeText, note].contains { !$0.trimmed.isEmpty } }
    /// The coin a coin fee is taken from.
    var feeSymbol: String { (mode == .convert ? toAsset : asset)?.symbol ?? "Coin" }

    /// Blank means "use the current price", unless that is only a sample.
    var conversionValueUSD: Decimal { Format.parse(valueUSDText) ?? suggestedValueUSD ?? 0 }
    var suggestedValueUSD: Decimal? { asset.isSamplePrice || !asset.hasPrice || quantity <= 0 ? nil : quantity * asset.currentPriceUSD }

    var canSave: Bool {
        let optionalFieldsAreReadable = [feeText, valueUSDText].allSatisfy { $0.trimmed.isEmpty || Format.parse($0) != nil }
        guard quantity > 0, rate > 0, optionalFieldsAreReadable else { return false }
        return switch mode {
        // Zero is a real answer here: airdrops and gifts.
        case .buy: Format.parse(amountText) != nil
        case .sell: amount > 0
        case .convert: toAsset != nil && toAsset?.id != asset.id && toQuantity > 0 && conversionValueUSD > 0
        }
    }

    var unitPriceUSD: Decimal? {
        mode != .convert && amount > 0 && quantity > 0 && rate > 0 ? amount / rate / quantity : nil
    }
    /// How far the rate paid is from the market. Positive means more per dollar.
    var rateGap: Decimal? {
        guard mode != .convert, let marketRate, rate > 0, rate != marketRate else { return nil }
        return rate - marketRate
    }
    var projectedBalance: Decimal? {
        guard let account, amount > 0, mode != .convert else { return nil }
        let feeInBase = feeCurrency == .base ? fee : feeCurrency == .usd ? fee * rate : 0
        return account.balance + (mode == .buy ? -amount : amount) - feeInBase
    }

    func save(with ledger: LedgerService) -> Bool {
        do {
            if mode == .convert {
                guard let toAsset else { return false }
                try ledger.convert(ConversionDraft(from: asset, fromQuantity: quantity, to: toAsset, toQuantity: toQuantity, valueUSD: conversionValueUSD,
                                                   fxRate: rate, feeAmount: fee > 0 ? fee : nil, date: date, note: note))
            } else {
                try ledger.save(TransactionDraft(type: mode == .buy ? .cryptoBuy : .cryptoSell, amount: amount, date: date, account: account, asset: asset,
                                                 assetQuantity: quantity, feeAmount: fee, feeCurrency: feeCurrency, fxRateUsed: rate,
                                                 marketFXRate: marketRate, note: note))
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
