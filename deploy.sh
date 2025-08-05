#!/bin/bash

# NFT Auction 合约部署脚本
# 使用方法: ./deploy.sh

set -e

# 自动加载.env文件
if [ -f .env ]; then
  export $(grep -v '^#' .env | xargs)
fi

echo "🚀 开始部署 NFT Auction 合约到 Sepolia 测试网..."

# 检查环境变量
if [ -z "$PRIVATE_KEY" ]; then
    echo "❌ 错误: 请设置 PRIVATE_KEY 环境变量"
    echo "使用方法: export PRIVATE_KEY=your_private_key_here"
    exit 1
fi

# 检查RPC URL
RPC_URL=${SEPOLIA_RPC_URL:-"https://sepolia.infura.io/v3/your_project_id"}

echo "📋 部署配置:"
echo "  RPC URL: $RPC_URL"
echo "  网络: Sepolia 测试网"

# 编译合约
echo "🔨 编译合约..."
forge build

# 执行部署
echo "📦 执行部署..."
forge script script/DeployNftAuction.s.sol:DeployNftAuctionScript \
    --rpc-url $RPC_URL \
    --broadcast \
    --verify \
    --legacy \
    -vvvv

echo "✅ 部署完成!"
echo ""
echo "📝 请记录以下信息:"
echo "  - 部署交易哈希"
echo "  - 合约地址"
echo "  - 手续费收集者地址"
echo ""
echo "🔗 查看部署结果:"
echo "  Sepolia Etherscan: https://sepolia.etherscan.io/"