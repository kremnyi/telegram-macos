import TelegramMedia
import ChatModeTypes; import CurrencyFormat
import Foundation

func installMessageTextUtilsHooks() {
    installMessageTextHooks(.init(currentContext: { appDelegate?.currentContext }, formatAmount: { $1 == "XTR" ? "XTR\($0)" : formatCurrencyAmount($0, currency: $1) }))
}
