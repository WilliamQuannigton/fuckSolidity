# NFT Auction 合约部署指南

## 概述
本指南将帮助你将 NftAuction 和 NftAuctionFactory 合约部署到 Sepolia 测试网。

## 前置条件

### 1. 环境准备
- 安装 Foundry: `curl -L https://foundry.paradigm.xyz | bash`
- 安装依赖: `forge install`
- 编译合约: `forge build`

### 2. 获取测试网资源
- **Sepolia ETH**: 从 [Sepolia Faucet](https://sepoliafaucet.com/) 获取测试ETH
- **Sepolia LINK**: 从 [Chainlink Faucet](https://faucets.chain.link/sepolia) 获取测试LINK

### 3. 配置环境变量
创建 `.env` 文件并设置以下变量：
```bash
# 部署者私钥 (请替换为你的实际私钥)
PRIVATE_KEY=your_private_key_here

# Sepolia测试网RPC URL (可选)
SEPOLIA_RPC_URL=https://sepolia.infura.io/v3/your_project_id
```

## 部署步骤

### 1. 验证配置
```bash
# 检查环境变量
echo $PRIVATE_KEY

# 验证合约编译
forge build
```

### 2. 执行部署
```bash
# 部署到Sepolia测试网
forge script script/DeployNftAuction.s.sol:DeployNftAuctionScript --rpc-url https://sepolia.infura.io/v3/your_project_id --broadcast --verify
```

### 3. 验证部署
部署完成后，脚本会输出以下信息：
- NftAuction 合约地址
- NftAuctionFactory 合约地址
- 手续费收集者地址
- 配置的价格预言机地址

## 合约配置

### 已配置的参数
- **CCIP Router**: `0xD0daae2231E9CB96b94C8512223533293C3693Bf` (Sepolia)
- **LINK Token**: `0x779877A7B0D9E8603169DdbD7836e478b4624789` (Sepolia)
- **ETH/USD Price Feed**: `0x694AA1769357215DE4FAC081bf1f309aDC325306` (Sepolia)
- **手续费收集者**: 部署者地址
- **允许的链**: Ethereum Sepolia

### 可选配置
如果需要支持其他代币，可以手动设置价格预言机：
```solidity
// 示例：设置USDC价格预言机
nftAuction.setPriceFeed(USDC_ADDRESS, USDC_PRICE_FEED_ADDRESS);
```

## 合约功能说明

### NftAuction 合约核心功能

#### 1. 拍卖管理
- **创建拍卖**: 通过Factory合约创建新的NFT拍卖
- **拍卖状态**: 跟踪拍卖的开始时间、结束时间、最高出价等
- **拍卖结束**: 自动或手动结束拍卖，转移NFT和资金

#### 2. 出价系统
- **ETH出价**: 支持使用ETH进行出价
- **ERC20出价**: 支持使用ERC20代币进行出价
- **价格转换**: 通过Chainlink价格预言机进行跨代币价格比较
- **出价验证**: 确保出价高于起拍价和当前最高出价

#### 3. 跨链功能 (CCIP)
- **跨链出价**: 支持从其他链发送出价
- **消息验证**: 验证跨链消息的源链和目标链
- **价格统一**: 通过价格预言机统一不同代币的价值

#### 4. 手续费系统
- **动态手续费**: 根据拍卖金额设置不同等级的手续费
- **手续费等级**: 
  - 0-1000: 5%
  - 1001-10000: 3%
  - 10001-100000: 2%
  - 100001+: 1%
- **手续费收集**: 自动收取并转移给指定的收集者

#### 5. 权限管理
- **所有者权限**: 合约所有者可以设置价格预言机、手续费收集者等
- **卖家权限**: 卖家可以在拍卖失败时取回NFT
- **Factory权限**: Factory合约可以创建拍卖

### NftAuctionFactory 合约功能

#### 1. 拍卖创建
- **批量创建**: 可以创建多个拍卖实例
- **参数验证**: 验证创建拍卖的参数
- **权限控制**: 只有授权的地址可以创建拍卖

#### 2. 拍卖管理
- **拍卖列表**: 维护所有创建的拍卖
- **拍卖移除**: 移除已完成的拍卖

### 使用示例

#### 1. 创建拍卖
```solidity
// 通过Factory创建拍卖
factory.createAuction(
    nftContract,        // NFT合约地址
    tokenId,           // NFT的tokenId
    startingPrice,     // 起拍价
    duration,          // 拍卖持续时间
    tokenAddress,      // 接受出价的代币地址 (address(0)表示ETH)
    sourceChainSelector // 源链选择器
);
```

#### 2. 出价
```solidity
// 使用ETH出价
auction.placeBid{value: bidAmount}(auctionId, address(0), bidAmount);

// 使用ERC20代币出价
auction.placeBid(auctionId, tokenAddress, bidAmount);
```

#### 3. 结束拍卖
```solidity
// 提取出价并结束拍卖
auction.withdrawBid(auctionId);

// 卖家取回NFT (当拍卖失败时)
auction.sellerWithdrawNFT(auctionId);
```

#### 4. 跨链出价
```solidity
// 发送跨链出价
auction.sendCrossChainBid(
    destinationChainSelector, // 目标链选择器
    receiver,                 // 接收合约地址
    auctionId,               // 拍卖ID
    bidAmount,               // 出价金额
    bidTokenAddress          // 出价代币地址
);
```

#### 5. 管理功能
```solidity
// 设置价格预言机
auction.setPriceFeed(tokenAddress, priceFeedAddress);

// 设置手续费收集者
auction.setFeeCollector(collectorAddress);

// 添加手续费等级
auction.addFeeTier(minAmount, maxAmount, feePercentage);

// 设置链白名单
auction.allowlistSourceChain(chainSelector, true);
auction.allowlistDestinationChain(chainSelector, true);
```

## 安全注意事项

1. **私钥安全**: 永远不要在代码中硬编码私钥
2. **测试网**: 确保在测试网上充分测试后再部署到主网
3. **权限管理**: 定期检查和更新合约权限设置
4. **资金安全**: 确保手续费收集者地址正确设置

## 故障排除

### 常见问题

1. **编译错误**
   ```bash
   # 清理并重新编译
   forge clean
   forge build
   ```

2. **部署失败**
   - 检查私钥是否正确
   - 确保账户有足够的Sepolia ETH
   - 验证RPC URL是否有效

3. **交易失败**
   - 检查gas limit设置
   - 验证合约地址是否正确
   - 确认函数参数格式

### 获取帮助
如果遇到问题，请检查：
- Foundry 文档: https://book.getfoundry.sh/
- Chainlink CCIP 文档: https://docs.chain.link/ccip
- Sepolia 测试网信息: https://sepolia.dev/

## 合约地址记录

部署完成后，请记录以下地址：

- **NftAuction**: `0x...`
- **NftAuctionFactory**: `0x...`
- **手续费收集者**: `0x...`

这些地址将用于后续的合约交互和验证。

## 测试报告

### 测试覆盖率

项目包含完整的测试套件，覆盖了所有主要功能：

#### 测试文件
- `test/NftAuction.t.sol` - NftAuction合约测试
- `test/NftAuctionFactory.t.sol` - NftAuctionFactory合约测试
- `test/CrossChainNftAuction.t.sol` - 跨链功能测试

#### 测试覆盖的功能
- ✅ 合约部署和初始化
- ✅ 拍卖创建和管理
- ✅ 出价系统 (ETH和ERC20)
- ✅ 拍卖结束和资金分配
- ✅ 手续费计算和收取
- ✅ 权限管理
- ✅ 价格预言机集成
- ✅ 跨链功能 (CCIP)
- ✅ 错误处理和边界情况

#### 生成测试报告
```bash
# 生成测试覆盖率报告
forge coverage

# 生成详细报告并输出到HTML
forge coverage --report lcov
genhtml lcov.info --output-dir coverage-report
```

#### 测试运行
```bash
# 运行所有测试
forge test

# 运行特定测试
forge test --match-contract NftAuctionTest
forge test --match-test testWithdrawBid

# 运行测试并显示详细日志
forge test -vvv

### 测试报告文档
详细的测试报告请查看: [TEST_REPORT.md](./TEST_REPORT.md) 

### sepolia 测试网合约部署地址
NftAuction: https://sepolia.etherscan.io/address/0x951098553349F84B64F0BF768766895413F5a905
NftAuctionFactory: https://sepolia.etherscan.io/address/0xB476b0C6E2354B9928505FeCb086edbf8dB4dfc6