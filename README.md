# 💳 PaymentGateway Smart Contract

یک قرارداد هوشمند برای مدیریت دریافت پرداخت‌ها با توکن‌های ERC20 و BNB در شبکه BSC، همراه با سیستم کارمزد، ثبت تراکنش‌ها، امکان بازگشت وجه (Refund)، سواپ توکن‌ها از طریق PancakeSwap و برداشت کارمزد.

---

## ✨ Features

✅ پرداخت با توکن ERC20  
✅ پرداخت مستقیم با BNB  
✅ ثبت هر پرداخت با `uniqueId` قابل پیگیری  
✅ محاسبه و ذخیره کارمزد به‌صورت Basis Point  
✅ سیستم Refund توسط Owner  
✅ سواپ توکن‌ها از طریق PancakeSwap Router  
✅ برداشت کارمزد به تفکیک هر توکن  
✅ برداشت عمومی دارایی‌ها  
✅ محافظت در برابر Reentrancy  
✅ استفاده از SafeERC20

---

## 📦 Contract Overview

کانترکت اصلی: `PaymentGateway`

ساختار ذخیره پرداخت:

```solidity
struct Payment {
    uint256 paymentId;
    bytes32 uniqueIdHash;
    address payer;
    address token; // address(0) = BNB
    uint256 tokenAmount; // net amount
    uint256 feeAmount;
    uint256 timestamp;
    bool refunded;
}
```
## ⚙️ Constructor
```
constructor(
    address _router,
    address _usdt,
    address _wbnb
)
```
## پارامترها:
```
| پارامتر   | توضیح                       |
| --------- | --------------------------- |
| `_router` | آدرس PancakeSwap Router     |
| `_usdt`   | آدرس USDT در شبکه           |
| `_wbnb`   | آدرس WBNB                   |
| Owner     | به صورت خودکار `msg.sender` |

```
## 💰 Payment Methods
```
payWithToken(address token, string uniqueId, uint256 amount)
```
نیازها:

قبلاً باید توکن به کانترکت approve شده باشد

uniqueId یکتا باشد

## ⚙️ Admin Functions
```
| تابع                       | توضیح                     |
| -------------------------- | ------------------------- |
| `setRouter(address)`       | تغییر آدرس Router         |
| `setUSDT(address)`         | تغییر USDT                |
| `setWBNB(address)`         | تغییر WBNB                |
| `setFeeBps(uint16)`        | تغییر مقدار کارمزد        |
| `setFeeRecipient(address)` | تغییر دریافت‌کننده کارمزد |
```

## 📜 Events
``` 
| Event                 | توضیح                  |
| --------------------- | ---------------------- |
| `PaymentReceived`     | ثبت پرداخت جدید        |
| `PaymentRefunded`     | انجام Refund           |
| `WithdrawalMade`      | برداشت وجه             |
| `SwapExecuted`        | اجرای عملیات سواپ      |
| `FeeRecipientChanged` | تغییر مقصد کارمزد      |
| `FeeBpsChanged`       | تغییر درصد کارمزد      |
| `DirectDeposit`       | واریز مستقیم BNB       |
| `DirectTokenTransfer` | ثبت انتقال مستقیم توکن |

```
## ⚠️ Disclaimer
```
این کد جهت استفاده مستقیم در محیط production نیاز به audit امنیتی دارد. توسعه‌دهنده هیچ مسئولیتی در قبال استفاده نادرست، ضرر یا سوءاستفاده از این قرارداد ندارد.
```
## 📄 License
MIT License