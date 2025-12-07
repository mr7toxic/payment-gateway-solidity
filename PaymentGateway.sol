// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ------------------------- Context -------------------------
abstract contract Context {
    function _msgSender() internal view virtual returns (address) {
        return msg.sender;
    }
}

// ------------------------- Ownable -------------------------
abstract contract Ownable is Context {
    address private _owner;
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    constructor(address initialOwner) {
        _owner = initialOwner;
        emit OwnershipTransferred(address(0), initialOwner);
    }

    modifier onlyOwner() {
        require(_owner == _msgSender(), "Ownable: caller is not owner");
        _;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "new owner=0");
        address previous = _owner;
        _owner = newOwner;
        emit OwnershipTransferred(previous, newOwner);
    }

    function owner() public view returns (address) {
        return _owner;
    }
}

// ------------------------- ReentrancyGuard -------------------------
abstract contract ReentrancyGuard {
    uint256 private _status;
    constructor() { _status = 1; }
    modifier nonReentrant() {
        require(_status != 2, "ReentrancyGuard: reentrant");
        _status = 2;
        _;
        _status = 1;
    }
}

// ------------------------- Interfaces -------------------------
interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address recipient, uint256 amount) external returns (bool);
    function approve(address spender, uint256 amount) external returns (bool);
    function transferFrom(address sender,address recipient,uint256 amount) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
}

interface IPancakeRouter {
    function swapExactETHForTokensSupportingFeeOnTransferTokens(
        uint amountOutMin, address[] calldata path, address to, uint deadline
    ) external payable;

    function swapExactTokensForTokensSupportingFeeOnTransferTokens(
        uint amountIn,uint amountOutMin,address[] calldata path,address to,uint deadline
    ) external;

    function swapExactTokensForETHSupportingFeeOnTransferTokens(
        uint amountIn,uint amountOutMin,address[] calldata path,address to,uint deadline
    ) external;
}

// ------------------------- SafeERC20 -------------------------
library SafeERC20 {
    function _callOptionalReturn(address token, bytes memory data) private {
        (bool success, bytes memory returndata) = token.call(data);
        require(success, "SafeERC20: low-level call failed");
        if (returndata.length > 0) {
            require(abi.decode(returndata, (bool)), "SafeERC20: ERC20 operation did not succeed");
        }
    }

    function safeTransfer(IERC20 token, address to, uint256 value) internal {
        _callOptionalReturn(address(token), abi.encodeWithSelector(token.transfer.selector, to, value));
    }
    function safeTransferFrom(IERC20 token,address from,address to,uint256 value) internal {
        _callOptionalReturn(address(token), abi.encodeWithSelector(token.transferFrom.selector, from, to, value));
    }
    function safeApprove(IERC20 token,address spender,uint256 value) internal {
        _callOptionalReturn(address(token), abi.encodeWithSelector(token.approve.selector, spender, value));
    }
}

// ------------------------- PaymentGateway -------------------------
contract PaymentGateway is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint16 public feeBps = 25; // 0.25%
    address public feeRecipient;
    address public router;
    address public usdt;
    address public wbnb;

    struct Payment {
        uint256 paymentId;
        bytes32 uniqueIdHash;
        address payer;
        address token; // address(0) for BNB
        uint256 tokenAmount; // net after fee
        uint256 feeAmount;
        uint256 timestamp;
        bool refunded;
    }

    uint256 private _paymentCounter;
    mapping(uint256 => Payment) public payments;
    mapping(bytes32 => uint256) private _uniqueIdHashToPaymentId;
    mapping(address => uint256) public collectedFees; // token => fee amount (token or address(0) for BNB)

    // ---------------- Events ----------------
    event PaymentReceived(uint256 indexed paymentId, bytes32 indexed uniqueIdHash, address indexed payer, address token, uint256 tokenAmount, uint256 feeAmount, uint256 timestamp);
    event PaymentRefunded(uint256 indexed paymentId, bytes32 indexed uniqueIdHash, address indexed payer, address token, uint256 tokenAmount, uint256 feeAmount, uint256 timestamp);
    event WithdrawalMade(address indexed to, address token, uint256 amount, uint256 timestamp);
    event SwapExecuted(address indexed executor, address tokenFrom, address tokenTo, uint256 amountIn, uint256 amountOutMin, address to, uint256 timestamp);
    event FeeRecipientChanged(address indexed previousRecipient, address indexed newRecipient);
    event FeeBpsChanged(uint16 previousBps, uint16 newBps);
    event DirectDeposit(address indexed sender, uint256 amount, uint256 timestamp);
    event DirectTokenTransfer(address indexed token, address indexed sender, uint256 amount, uint256 timestamp);

    constructor(address _router, address _usdt, address _wbnb) Ownable(msg.sender) {
        require(_router != address(0), "router required");
        require(_usdt != address(0), "USDT required");
        require(_wbnb != address(0), "WBNB required");
        router = _router;
        usdt = _usdt;
        wbnb = _wbnb;
        feeRecipient = msg.sender;
        _paymentCounter = 1;
    }

    // ---------- internal helpers ----------
    function _nextPaymentId() internal returns (uint256) {
        return _paymentCounter++;
    }

    function _hashUniqueId(string calldata uniqueId) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(uniqueId));
    }

    function _recordPaymentBytes(
        bytes32 uid,
        address payer,
        address token,
        uint256 net,
        uint256 fee
    ) internal {
        uint256 pid = _nextPaymentId();

        Payment storage p = payments[pid];
        p.paymentId = pid;
        p.uniqueIdHash = uid;
        p.payer = payer;
        p.token = token;
        p.tokenAmount = net;
        p.feeAmount = fee;
        p.timestamp = block.timestamp;
        p.refunded = false;

        _uniqueIdHashToPaymentId[uid] = pid;
        collectedFees[token] += fee;

        emit PaymentReceived(pid, uid, payer, token, net, fee, block.timestamp);
    }

    // ---------- Payments ----------
    function payWithToken(
        address token,
        string calldata uniqueId,
        uint256 amount
    ) external nonReentrant {
        require(token != address(0), "token=0");
        require(amount > 0, "amount=0");
        require(bytes(uniqueId).length > 0, "uniqueId required");

        bytes32 uid = _hashUniqueId(uniqueId);
        require(_uniqueIdHashToPaymentId[uid] == 0, "uniqueId used");

        IERC20 t = IERC20(token);
        uint256 allowance = t.allowance(msg.sender, address(this));
        require(allowance >= amount, "insufficient allowance; please approve first");

        uint256 beforeBal = t.balanceOf(address(this));
        t.safeTransferFrom(msg.sender, address(this), amount);
        uint256 received = t.balanceOf(address(this)) - beforeBal;
        require(received > 0, "no tokens received");

        uint256 fee = (received * feeBps) / 10000;
        uint256 net = received - fee;

        _recordPaymentBytes(uid, msg.sender, token, net, fee);
    }

    function payWithBNB(string calldata uniqueId) external payable nonReentrant {
        require(msg.value > 0, "BNB required");
        require(bytes(uniqueId).length > 0, "uniqueId required");

        bytes32 uid = _hashUniqueId(uniqueId);
        require(_uniqueIdHashToPaymentId[uid] == 0, "uniqueId used");

        uint256 fee = (msg.value * feeBps) / 10000;
        uint256 net = msg.value - fee;

        _recordPaymentBytes(uid, msg.sender, address(0), net, fee);
    }

    // ---------- Refund ----------
    function refund(uint256 paymentId) external onlyOwner nonReentrant {
        Payment storage p = payments[paymentId];
        require(p.paymentId != 0, "payment not found");
        require(!p.refunded, "already refunded");

        p.refunded = true;

        if (p.token == address(0)) {
            (bool sent,) = p.payer.call{value: p.tokenAmount}("");
            require(sent, "BNB refund failed");
        } else {
            IERC20(p.token).safeTransfer(p.payer, p.tokenAmount);
        }

        emit PaymentRefunded(paymentId, p.uniqueIdHash, p.payer, p.token, p.tokenAmount, p.feeAmount, block.timestamp);
    }

    // ---------- Query ----------
    function getPaymentByUniqueId(string calldata uniqueId) external view returns (
        uint256 paymentId,
        bytes32 uniqueIdHash,
        address payer,
        address token,
        uint256 tokenAmount,
        uint256 feeAmount,
        uint256 timestamp,
        bool refunded
    ) {
        bytes32 uid = _hashUniqueId(uniqueId);
        uint256 pid = _uniqueIdHashToPaymentId[uid];
        require(pid != 0, "not found");
        Payment storage p = payments[pid];
        return (p.paymentId, p.uniqueIdHash, p.payer, p.token, p.tokenAmount, p.feeAmount, p.timestamp, p.refunded);
    }

    // ---------- Swap helpers ----------
    function _availableBalance(address token) internal view returns (uint256) {
        if (token == address(0)) {
            uint256 bal = address(this).balance;
            uint256 feeBal = collectedFees[address(0)];
            return bal > feeBal ? bal - feeBal : 0;
        } else {
            uint256 bal = IERC20(token).balanceOf(address(this));
            uint256 feeBal = collectedFees[token];
            return bal > feeBal ? bal - feeBal : 0;
        }
    }

    // ---------- Swap functions ----------
    function swapBNBToToken(uint256 amountOutMin, address to, address[] calldata path) external onlyOwner nonReentrant {
        require(path.length >= 2 && path[0] == wbnb, "path must start with WBNB");
        uint256 amountIn = _availableBalance(address(0));
        require(amountIn > 0, "no free BNB to swap");

        IPancakeRouter(router).swapExactETHForTokensSupportingFeeOnTransferTokens{value: amountIn}(
            amountOutMin, path, to, block.timestamp + 600
        );

        emit SwapExecuted(msg.sender, address(0), path[path.length - 1], amountIn, amountOutMin, to, block.timestamp);
    }

    function swapTokenToUSDT(address tokenIn, uint256 amountIn, uint256 amountOutMin, address to, address[] calldata path) external onlyOwner nonReentrant {
        require(path.length >= 2 && path[path.length - 1] == usdt, "path must end with USDT");
        uint256 avail = _availableBalance(tokenIn);
        require(avail >= amountIn, "not enough free tokenIn");

        IERC20(tokenIn).safeApprove(router, 0);
        IERC20(tokenIn).safeApprove(router, amountIn);

        IPancakeRouter(router).swapExactTokensForTokensSupportingFeeOnTransferTokens(
            amountIn, amountOutMin, path, to, block.timestamp + 600
        );

        emit SwapExecuted(msg.sender, tokenIn, usdt, amountIn, amountOutMin, to, block.timestamp);
    }

    function swapAnyToAny(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 amountOutMin,
        address to,
        address[] calldata path
    ) external onlyOwner nonReentrant {
        require(path.length >= 2, "invalid path");
        require(path[0] == (tokenIn == address(0) ? wbnb : tokenIn), "path start mismatch");
        require(path[path.length - 1] == (tokenOut == address(0) ? wbnb : tokenOut), "path end mismatch");

        if (tokenIn == address(0)) {
            uint256 avail = _availableBalance(address(0));
            require(avail >= amountIn, "not enough free BNB");
            IPancakeRouter(router).swapExactETHForTokensSupportingFeeOnTransferTokens{value: amountIn}(
                amountOutMin, path, to, block.timestamp + 600
            );
        } else if (tokenOut == address(0)) {
            uint256 avail = _availableBalance(tokenIn);
            require(avail >= amountIn, "not enough free tokenIn");
            IERC20(tokenIn).safeApprove(router, 0);
            IERC20(tokenIn).safeApprove(router, amountIn);
            IPancakeRouter(router).swapExactTokensForETHSupportingFeeOnTransferTokens(
                amountIn, amountOutMin, path, to, block.timestamp + 600
            );
        } else {
            uint256 avail = _availableBalance(tokenIn);
            require(avail >= amountIn, "not enough free tokenIn");
            IERC20(tokenIn).safeApprove(router, 0);
            IERC20(tokenIn).safeApprove(router, amountIn);
            IPancakeRouter(router).swapExactTokensForTokensSupportingFeeOnTransferTokens(
                amountIn, amountOutMin, path, to, block.timestamp + 600
            );
        }

        emit SwapExecuted(msg.sender, tokenIn, tokenOut, amountIn, amountOutMin, to, block.timestamp);
    }

    // ---------- Withdraw fee-only ----------
    function withdrawFees(address to, address token, uint256 amount) external onlyOwner nonReentrant {
        require(to != address(0), "invalid to");
        uint256 available = collectedFees[token];
        require(amount > 0 && amount <= available, "amount>available fees");

        collectedFees[token] -= amount;

        if (token == address(0)) {
            (bool sent,) = to.call{value: amount}("");
            require(sent, "BNB withdraw failed");
        } else {
            IERC20(token).safeTransfer(to, amount);
        }

        emit WithdrawalMade(to, token, amount, block.timestamp);
    }

    // ---------- General withdraw ----------
    function withdraw(address to, address token, uint256 amount) external onlyOwner nonReentrant {
        require(to != address(0), "invalid to");
        if (token == address(0)) {
            require(address(this).balance >= amount, "insufficient BNB");
            (bool sent,) = to.call{value: amount}("");
            require(sent, "BNB withdraw failed");
        } else {
            IERC20(token).safeTransfer(to, amount);
        }
        emit WithdrawalMade(to, token, amount, block.timestamp);
    }

    // ---------- Admin ----------
    function setRouter(address _router) external onlyOwner { router = _router; }
    function setUSDT(address _usdt) external onlyOwner { usdt = _usdt; }
    function setWBNB(address _wbnb) external onlyOwner { wbnb = _wbnb; }
    function setFeeBps(uint16 _bps) external onlyOwner {
        emit FeeBpsChanged(feeBps, _bps);
        feeBps = _bps;
    }
    function setFeeRecipient(address _recipient) external onlyOwner {
        emit FeeRecipientChanged(feeRecipient, _recipient);
        feeRecipient = _recipient;
    }

    // ---------- Direct transfers / bookkeeping ----------
    receive() external payable {
        emit DirectDeposit(msg.sender, msg.value, block.timestamp);
    }

    fallback() external payable {
        if (msg.value > 0) {
            emit DirectDeposit(msg.sender, msg.value, block.timestamp);
        }
    }

    // manual bookkeeping for ERC20 direct transfers
    function recordExternalTokenDeposit(address token, uint256 amount, address sender) external onlyOwner {
        emit DirectTokenTransfer(token, sender, amount, block.timestamp);
    }
}