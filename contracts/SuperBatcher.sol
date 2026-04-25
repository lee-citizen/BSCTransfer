// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title SuperBatcher
 * @dev 工业级批量转账工具：支持 ERC20 (USDT) 授权转账与原生代币 (BNB) 转账
 * 针对 200+ 笔转账进行了 Gas 优化，并具备应急提取功能
 */
interface IERC20 {
    function transferFrom(
        address sender,
        address recipient,
        uint256 amount
    ) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
}

contract SuperBatcher {
    address public owner;

    // 事件：用于前端追踪批量转账结果
    event BatchTokenTransferred(
        address indexed token,
        uint256 totalRecipients,
        uint256 totalAmount
    );
    event BatchBNBTransferred(uint256 totalRecipients, uint256 totalAmount);
    event EmergencyWithdraw(address indexed token, uint256 amount);

    constructor() {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "Not the owner");
        _;
    }

    /**
     * @notice 批量转账 USDT 或其他 ERC20 代币 (授权模式)
     * @dev 要求用户必须先对本合约地址进行 approve 授权
     * @param token 代币合约地址 (测试网 USDT: 0x337610d27c682E347C9cD60BD4b3b107C9d34dDd)
     * @param recipients 接收者地址数组
     * @param amounts 对应的金额数组 (单位取决于代币精度，通常为 10^18)
     */
    function batchTransferToken(
        address token,
        address[] calldata recipients,
        uint256[] calldata amounts
    ) external onlyOwner {
        uint256 size = recipients.length;
        require(size == amounts.length, "Array mismatch");

        IERC20 erc20 = IERC20(token);
        uint256 total = 0;

        for (uint256 i = 0; i < size; ) {
            // 如果其中任何一笔转账失败，整个交易会回滚，资金安全无损
            require(
                erc20.transferFrom(msg.sender, recipients[i], amounts[i]),
                "Transfer failed"
            );
            total += amounts[i];

            // 使用 unchecked 节省循环索引带来的 Gas 开销
            unchecked {
                i++;
            }
        }

        emit BatchTokenTransferred(token, size, total);
    }

    /**
     * @notice 批量转账原生 BNB
     * @dev 调用时需在 value 中传入足够的 BNB 总额
     */
    function batchTransferBNB(
        address payable[] calldata recipients,
        uint256[] calldata amounts
    ) external payable onlyOwner {
        uint256 size = recipients.length;
        require(size == amounts.length, "Array mismatch");

        uint256 total = 0;
        for (uint256 i = 0; i < size; ) {
            (bool success, ) = recipients[i].call{value: amounts[i]}("");
            require(success, "BNB Transfer failed");
            total += amounts[i];
            unchecked {
                i++;
            }
        }

        // 交易结束后，如果有多余的 BNB (value 传多了)，自动退还给管理员
        uint256 remainder = address(this).balance;
        if (remainder > 0) {
            (bool success, ) = payable(owner).call{value: remainder}("");
            require(success, "Refund failed");
        }

        emit BatchBNBTransferred(size, total);
    }

    /**
     * @notice 应急功能：提取合约里可能误入的代币或 BNB
     * @param token 若提取 BNB 请传 0x0000000000000000000000000000000000000000
     */
    function emergencyWithdraw(address token) external onlyOwner {
        if (token == address(0)) {
            uint256 amount = address(this).balance;
            (bool success, ) = payable(owner).call{value: amount}("");
            require(success, "BNB withdrawal failed");
            emit EmergencyWithdraw(address(0), amount);
        } else {
            IERC20 erc20 = IERC20(token);
            uint256 balance = erc20.balanceOf(address(this));
            (bool success, ) = token.call(
                abi.encodeWithSignature(
                    "transfer(address,uint256)",
                    owner,
                    balance
                )
            );
            require(success, "Withdraw failed");
            emit EmergencyWithdraw(token, balance);
        }
    }

    /**
     * @notice 修改管理员地址
     */
    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Zero address");
        owner = newOwner;
    }

    // 允许合约接收 BNB（用于支持退款逻辑）
    receive() external payable {}
}
