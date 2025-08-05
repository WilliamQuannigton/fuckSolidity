// SPDX-License-Identifier: MIT

pragma solidity ^0.8.22;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC721/utils/ERC721Holder.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import "@chainlink/contracts-ccip/src/v0.8/ccip/interfaces/IRouterClient.sol";
import "@chainlink/contracts-ccip/src/v0.8/ccip/libraries/Client.sol";
import "@chainlink/contracts-ccip/src/v0.8/ccip/applications/CCIPReceiver.sol";

contract NftAuction is CCIPReceiver, Ownable, Initializable, UUPSUpgradeable, ERC721Holder {
    struct Auction {
        address seller;
        uint256 startingPrice;
        uint256 startTime;
        uint256 endTime;
        uint256 highestBid;
        address highestBidder;
        bool ended;
        uint256 duration;
        address nftContract;
        uint256 tokenId;
        address tokenAddress;
        uint64 sourceChainSelector;
        string sourceChainName;
    }

    struct CrossChainBid {
        address bidder;
        uint256 amount;
        uint64 sourceChainSelector;
        string sourceChainName;
        uint256 timestamp;
        bool processed;
    }

    struct FeeTier {
        uint256 minAmount;
        uint256 maxAmount;
        uint256 feePercentage; // 以基点为单位 (1% = 100)
    }

    Auction[] public auctions;
    mapping(uint256 => Auction) public auctionIdToAuction;
    uint256 public auctionId;
    mapping(address => AggregatorV3Interface) public priceFeeds;
    
    // 动态手续费相关
    FeeTier[] public feeTiers;
    uint256 public constant BASIS_POINTS = 10000; // 100% = 10000
    uint256 public constant MIN_FEE_PERCENTAGE = 50; // 0.5%
    uint256 public constant MAX_FEE_PERCENTAGE = 500; // 5%
    address public feeCollector;

    // CCIP 跨链相关
    IRouterClient private i_router;
    IERC20 private i_linkToken;
    mapping(uint64 => bool) public allowlistedDestinationChains;
    mapping(uint64 => bool) public allowlistedSourceChains;
    mapping(bytes32 => bool) public failedMessages;
    mapping(uint64 => string) public chainNames;

    event BidPlaced(uint256 indexed auctionId, address indexed bidder, address indexed tokenAddress, uint256 amount);
    event AuctionEnded(uint256 indexed auctionId, address indexed winner, address indexed tokenAddress, uint256 amount, uint256 fee);
    event AuctionCreated(uint256 indexed auctionId, address indexed seller, address indexed nftContract, uint256 tokenId, uint256 startingPrice, uint256 duration, address tokenAddress);
    event FeeTierAdded(uint256 minAmount, uint256 maxAmount, uint256 feePercentage);
    event FeeTierUpdated(uint256 tierIndex, uint256 minAmount, uint256 maxAmount, uint256 feePercentage);
    event FeeTierRemoved(uint256 tierIndex);
    event FeeCollectorUpdated(address indexed oldCollector, address indexed newCollector);
    event CrossChainBidPlaced(uint256 indexed auctionId, address indexed bidder, uint256 amount, uint64 sourceChainSelector, string sourceChainName, uint256 timestamp, address bidTokenAddress);
    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed destinationChainSelector,
        address receiver,
        uint256 auctionId,
        address bidder,
        uint256 amount,
        uint256 fees
    );
    event MessageReceived(
        bytes32 indexed messageId,
        uint64 indexed sourceChainSelector,
        address sender,
        uint256 auctionId,
        address bidder,
        uint256 amount
    );

    error NotEnoughBalance(uint256 currentBalance, uint256 calculatedFees);
    error NothingToWithdraw();
    error FailedToWithdrawEth(address owner, address target, uint256 value);
    error DestinationChainNotAllowlisted(uint64 destinationChainSelector);
    error SourceChainNotAllowlisted(uint64 sourceChainSelector);
    error SenderNotAllowlisted(address sender);
    error InvalidReceiverAddress();

    constructor(address _router, address _link) CCIPReceiver(_router) Ownable(msg.sender) {
        i_router = IRouterClient(_router);
        i_linkToken = IERC20(_link);

        // 初始化支持的链
        _initializeSupportedChains();

        _initializeFeeTiers();
    }

    function _initializeSupportedChains() internal {
        // Ethereum Sepolia
        allowlistedDestinationChains[16015286601757825753] = true;
        allowlistedSourceChains[16015286601757825753] = true;
        chainNames[16015286601757825753] = "Ethereum Sepolia";
        
        // Polygon Mumbai
        allowlistedDestinationChains[12532609583862916517] = true;
        allowlistedSourceChains[12532609583862916517] = true;  
        chainNames[12532609583862916517] = "Polygon Mumbai";
        
        // Avalanche Fuji
        allowlistedDestinationChains[14767482510784806043] = true;
        allowlistedSourceChains[14767482510784806043] = true;
        chainNames[14767482510784806043] = "Avalanche Fuji";
    }

    function _initializeFeeTiers() internal {
        // 初始化默认手续费等级
        feeTiers.push(FeeTier(0, 1000, 500)); // 0-1000: 5%
        feeTiers.push(FeeTier(1001, 10000, 300)); // 1001-10000: 3%
        feeTiers.push(FeeTier(10001, 100000, 200)); // 10001-100000: 2%
        feeTiers.push(FeeTier(100001, type(uint256).max, 100)); // 100001+: 1%
        
        feeCollector = owner();
    }

    function setPriceFeed(address _tokenAddress, address _priceFeed) public onlyOwner {
        priceFeeds[_tokenAddress] = AggregatorV3Interface(_priceFeed);
    }

    function getLatestPrice(address _tokenAddress) public view returns(int256) {
        AggregatorV3Interface priceFeed = priceFeeds[_tokenAddress];
        (, int256 price, , ,) = priceFeed.latestRoundData();
        return price;
    }

    /**
     * @dev 添加手续费等级
     */
    function addFeeTier(uint256 _minAmount, uint256 _maxAmount, uint256 _feePercentage) external onlyOwner {
        require(_minAmount < _maxAmount, "Invalid amount range");
        require(_feePercentage >= MIN_FEE_PERCENTAGE && _feePercentage <= MAX_FEE_PERCENTAGE, "Invalid fee percentage");
        
        feeTiers.push(FeeTier(_minAmount, _maxAmount, _feePercentage));
        
        emit FeeTierAdded(_minAmount, _maxAmount, _feePercentage);
    }

    /**
     * @dev 更新手续费等级
     */
    function updateFeeTier(uint256 _tierIndex, uint256 _minAmount, uint256 _maxAmount, uint256 _feePercentage) external onlyOwner {
        require(_tierIndex < feeTiers.length, "Invalid tier index");
        require(_minAmount < _maxAmount, "Invalid amount range");
        require(_feePercentage >= MIN_FEE_PERCENTAGE && _feePercentage <= MAX_FEE_PERCENTAGE, "Invalid fee percentage");
        
        feeTiers[_tierIndex] = FeeTier(_minAmount, _maxAmount, _feePercentage);
        
        emit FeeTierUpdated(_tierIndex, _minAmount, _maxAmount, _feePercentage);
    }

    /**
     * @dev 移除手续费等级
     */
    function removeFeeTier(uint256 _tierIndex) external onlyOwner {
        require(_tierIndex < feeTiers.length, "Invalid tier index");
        require(feeTiers.length > 1, "Cannot remove last tier");
        
        // 移除指定等级
        for (uint256 i = _tierIndex; i < feeTiers.length - 1; i++) {
            feeTiers[i] = feeTiers[i + 1];
        }
        feeTiers.pop();
        
        emit FeeTierRemoved(_tierIndex);
    }

    /**
     * @dev 根据拍卖金额计算手续费 usdt
     */
    function calculateFee(uint256 _amount) public view returns (uint256) {
        for (uint256 i = 0; i < feeTiers.length; i++) {
            if (_amount >= feeTiers[i].minAmount && _amount <= feeTiers[i].maxAmount) {
                return (_amount * feeTiers[i].feePercentage) / BASIS_POINTS;
            }
        }
        return 0; // 如果没有匹配的等级，返回0
    }

    /**
     * @dev 获取手续费等级信息
     */
    function getFeeTier(uint256 _tierIndex) external view returns (uint256 minAmount, uint256 maxAmount, uint256 feePercentage) {
        require(_tierIndex < feeTiers.length, "Invalid tier index");
        FeeTier memory tier = feeTiers[_tierIndex];
        return (tier.minAmount, tier.maxAmount, tier.feePercentage);
    }

    /**
     * @dev 获取手续费等级总数
     */
    function getFeeTierCount() external view returns (uint256) {
        return feeTiers.length;
    }

    /**
     * @dev 设置手续费收集者
     */
    function setFeeCollector(address _feeCollector) external onlyOwner {
        require(_feeCollector != address(0), "Invalid fee collector");
        address oldCollector = feeCollector;
        feeCollector = _feeCollector;
        
        emit FeeCollectorUpdated(oldCollector, _feeCollector);
    }

    /**
     * @dev 获取拍卖信息
     */
    function getAuction(uint256 _auctionId) external view returns (
        address seller,
        uint256 startingPrice,
        uint256 startTime,
        uint256 endTime,
        uint256 highestBid,
        address highestBidder,
        bool ended,
        uint256 duration,
        address nftContract,
        uint256 tokenId,
        address tokenAddress
    ) {
        Auction storage auction = auctionIdToAuction[_auctionId];
        return (
            auction.seller,
            auction.startingPrice,
            auction.startTime,
            auction.endTime,
            auction.highestBid,
            auction.highestBidder,
            auction.ended,
            auction.duration,
            auction.nftContract,
            auction.tokenId,
            auction.tokenAddress
        );
    }

    function createAuction(address _nftContract, uint256 _tokenId, uint256 _startingPrice, uint256 _duration, address _tokenAddress, uint64 _sourceChainSelector) external {
        require(_startingPrice > 0, "Starting price must be greater than 0");
        require(_duration > 10 minutes, "Duration must be greater than 10 minutes");

        auctionIdToAuction[auctionId] = Auction({
            seller: msg.sender,
            startingPrice: _startingPrice,
            startTime: block.timestamp,
            endTime: block.timestamp + _duration,
            highestBid: 0,
            highestBidder: address(0),
            ended: false,
            duration: _duration,
            nftContract: _nftContract,
            tokenId: _tokenId,
            tokenAddress: _tokenAddress,
            sourceChainSelector: _sourceChainSelector,
            sourceChainName: chainNames[_sourceChainSelector]
        });
        auctions.push(auctionIdToAuction[auctionId]);
        uint256 currentAuctionId = auctionId;
        auctionId++;
        
        // 只有当NFT不在当前合约中时才转移
        if (IERC721(_nftContract).ownerOf(_tokenId) != address(this)) {
            IERC721(_nftContract).transferFrom(msg.sender, address(this), _tokenId);
        }
        
        emit AuctionCreated(currentAuctionId, msg.sender, _nftContract, _tokenId, _startingPrice, _duration, _tokenAddress);
    }

    /**
     * @dev 跨链出价 - 发送跨链消息到目标链
     */
    function sendCrossChainBid(
        uint64 _destinationChainSelector,
        address _receiver,
        uint256 _auctionId,
        uint256 _bidAmount,
        address _bidTokenAddress
    ) external payable returns (bytes32 messageId) {
        // 验证目标链是否被允许
        if (!allowlistedDestinationChains[_destinationChainSelector])
            revert DestinationChainNotAllowlisted(_destinationChainSelector);

        // 验证接收者地址
        if (_receiver == address(0)) revert InvalidReceiverAddress();

        // 如果使用ERC20代币出价，需要先转入代币
        if (_bidTokenAddress != address(0)) {
            IERC20(_bidTokenAddress).transferFrom(msg.sender, address(this), _bidAmount);
        }

        // 创建跨链消息，包含代币地址
        Client.EVM2AnyMessage memory evm2AnyMessage = _buildCCIPMessage(
            _receiver,
            _auctionId,
            msg.sender,
            _bidAmount,
            _bidTokenAddress
        );

        // 获取发送消息的费用
        uint256 fees = i_router.getFee(_destinationChainSelector, evm2AnyMessage);

        // 验证是否有足够的ETH支付费用
        uint256 requiredEth = fees;
        if (_bidTokenAddress == address(0)) {
            // 如果用ETH出价，需要额外的ETH
            requiredEth += _bidAmount;
        }
        
        if (msg.value < requiredEth)
            revert NotEnoughBalance(msg.value, requiredEth);

        // 发送CCIP消息
        messageId = i_router.ccipSend{value: fees}(
            _destinationChainSelector,
            evm2AnyMessage
        );

        // 发出事件
        emit MessageSent(
            messageId,
            _destinationChainSelector,
            _receiver,
            _auctionId,
            msg.sender,
            _bidAmount,
            fees
        );

        // 返回剩余的ETH给用户
        uint256 remainingValue = msg.value - requiredEth;
        if (remainingValue > 0) {
            payable(msg.sender).transfer(remainingValue);
        }

        return messageId;
    }

    /**
     * @dev 构建CCIP消息
     */
    function _buildCCIPMessage(
        address _receiver,
        uint256 _auctionId,
        address _bidder,
        uint256 _bidAmount,
        address _bidTokenAddress
    ) private pure returns (Client.EVM2AnyMessage memory) {
        // 编码消息数据，包含代币地址信息
        bytes memory data = abi.encode(_auctionId, _bidder, _bidAmount, _bidTokenAddress);
        
        return
            Client.EVM2AnyMessage({
                receiver: abi.encode(_receiver),
                data: data,
                tokenAmounts: new Client.EVMTokenAmount[](0), // 不发送代币
                extraArgs: Client._argsToBytes(
                    Client.EVMExtraArgsV1({gasLimit: 200_000})
                ),
                feeToken: address(0) // 使用原生代币支付费用
            });
    }

    /**
     * @dev 处理接收到的CCIP消息
     */
    function _ccipReceive(
        Client.Any2EVMMessage memory any2EvmMessage
    ) internal override {
        // 验证源链是否被允许
        if (!allowlistedSourceChains[any2EvmMessage.sourceChainSelector])
            revert SourceChainNotAllowlisted(any2EvmMessage.sourceChainSelector);

        // 解码消息数据，包含代币地址
        (uint256 targetAuctionId, address bidder, uint256 bidAmount, address bidTokenAddress) = abi.decode(
            any2EvmMessage.data,
            (uint256, address, uint256, address)
        );

        // 处理跨链出价
        _processCrossChainBid(targetAuctionId, bidder, bidAmount, any2EvmMessage.sourceChainSelector, bidTokenAddress);

        // 发出事件
        emit MessageReceived(
            any2EvmMessage.messageId,
            any2EvmMessage.sourceChainSelector,
            abi.decode(any2EvmMessage.sender, (address)),
            targetAuctionId,
            bidder,
            bidAmount
        );
    }

    /**
     * @dev 处理跨链出价逻辑
     */
    function _processCrossChainBid(
        uint256 _auctionId,
        address _bidder,
        uint256 _bidAmount,
        uint64 _sourceChainSelector,
        address _bidTokenAddress
    ) internal {
        Auction storage auction = auctionIdToAuction[_auctionId];
        require(!auction.ended && auction.endTime > block.timestamp, "Auction not active");

        // 使用价格换算进行比较，就像本地出价一样
        uint256 bidValue = _bidAmount * uint256(getLatestPrice(_bidTokenAddress));
        // auction.startingPrice 是金额（token 的数量），getLatestPrice 返回价格（如 USD/Token），两者相乘得到以 USD 为单位的价值
        uint256 startingValue = auction.startingPrice * uint256(getLatestPrice(auction.tokenAddress));
        uint256 currentHighestValue = auction.highestBid > 0 ? 
            auction.highestBid * uint256(getLatestPrice(auction.tokenAddress)) : 0;

        require(bidValue >= startingValue, "Bid too low");
        require(bidValue > currentHighestValue, "Bid not higher than current highest");

        // 退还之前的最高出价（如果存在）- 注意这里需要区分本地和跨链出价
        if (auction.highestBid > 0 && auction.highestBidder != address(0)) {
            // 由于跨链出价无法直接退还代币到原链，这里标记为待处理
            // 实际实现中可能需要记录退款信息，通过其他机制处理
            if(auction.tokenAddress == address(0)){
                payable(auction.highestBidder).transfer(auction.highestBid);
            } else {
                IERC20(auction.tokenAddress).transfer(auction.highestBidder, auction.highestBid);
            }
        }

        // 更新拍卖状态 - 注意跨链出价不会实际转移代币到本合约
        auction.highestBid = _bidAmount;
        auction.highestBidder = _bidder;
        auction.tokenAddress = _bidTokenAddress;

        // 记录跨链出价
        emit CrossChainBidPlaced(
            _auctionId,
            _bidder,
            _bidAmount,
            _sourceChainSelector,
            chainNames[_sourceChainSelector],
            block.timestamp,
            _bidTokenAddress
        );
    }

    function placeBid(uint256 _auctionId, address _tokenAddress, uint256 _amount) public payable {
        Auction storage auction = auctionIdToAuction[_auctionId];
        require(!auction.ended && auction.endTime > block.timestamp, "Auction not active");

        uint256 bidValue;
        if (_tokenAddress == address(0)) {
            _amount = msg.value;
        }
        bidValue = _amount * uint256(getLatestPrice(_tokenAddress));

        require(
            bidValue >= auction.startingPrice * uint256(getLatestPrice(auction.tokenAddress)) 
            && 
            bidValue > auction.highestBid * uint256(getLatestPrice(auction.tokenAddress)),
             "Bid is too low"
        );

        //ERC20 Token
        if(_tokenAddress != address(0)){
            IERC20(_tokenAddress).transferFrom(msg.sender, address(this), _amount);
        }

        // payback previous highest bidder
        if(auction.highestBid > 0) {
            if(auction.tokenAddress == address(0)){
                payable(auction.highestBidder).transfer(auction.highestBid);
            } else {
                IERC20(auction.tokenAddress).transfer(auction.highestBidder, auction.highestBid);
            }
        }

        auction.highestBid = _amount;
        auction.highestBidder = msg.sender;
        auction.tokenAddress = _tokenAddress;

        emit BidPlaced(_auctionId, msg.sender, _tokenAddress, _amount);
    }

    function withdrawBid(uint256 _auctionId) public onlyOwner{
        Auction storage auction = auctionIdToAuction[_auctionId];
        require(!auction.ended && auction.endTime < block.timestamp, "Auction not ended");

        uint256 finalAmount = auction.highestBid;
        uint256 fee = 0;
        
        if (auction.highestBidder != address(0)) {
            // 有获胜者的情况
            IERC721(auction.nftContract).transferFrom(address(this), auction.highestBidder, auction.tokenId);
            
            // 计算并收取手续费
            if (auction.highestBid > 0) {
                fee = calculateFee(auction.highestBid);
                finalAmount = auction.highestBid - fee;
                
                // 转移手续费给收集者
                if (fee > 0) {
                    if(auction.tokenAddress == address(0)) {
                        payable(feeCollector).transfer(fee);
                    } else {
                        IERC20(auction.tokenAddress).transfer(feeCollector, fee);
                    }
                }
            }

            // 转移剩余金额给卖家
            if(auction.tokenAddress == address(0)) {
                payable(auction.seller).transfer(finalAmount);
            } else {
                IERC20(auction.tokenAddress).transfer(auction.seller, finalAmount);
            }
        } else {
            // 没有出价的情况，NFT归还给卖家
            IERC721(auction.nftContract).transferFrom(address(this), auction.seller, auction.tokenId);
        }
        
        auction.ended = true;
        emit AuctionEnded(_auctionId, auction.highestBidder, auction.tokenAddress, auction.highestBid, fee);
    }

    /**
     * @dev 卖家取回NFT（当拍卖失败时）
     */
    function sellerWithdrawNFT(uint256 _auctionId) external {
        Auction storage auction = auctionIdToAuction[_auctionId];
        require(msg.sender == auction.seller, "Only seller can withdraw");
        require(!auction.ended && auction.endTime < block.timestamp, "Auction not ended or already ended");
        require(auction.highestBidder == address(0), "Auction has bids");
        
        // NFT归还给卖家
        IERC721(auction.nftContract).transferFrom(address(this), auction.seller, auction.tokenId);
        
        auction.ended = true;
        emit AuctionEnded(_auctionId, address(0), auction.tokenAddress, 0, 0);
    }

    // ============ CCIP 管理功能 ============

    /**
     * @dev 添加允许的目标链
     */
    function allowlistDestinationChain(
        uint64 _destinationChainSelector,
        bool allowed
    ) external onlyOwner {
        allowlistedDestinationChains[_destinationChainSelector] = allowed;
    }

    /**
     * @dev 添加允许的源链
     */
    function allowlistSourceChain(
        uint64 _sourceChainSelector,
        bool allowed
    ) external onlyOwner {
        allowlistedSourceChains[_sourceChainSelector] = allowed;
    }

    /**
     * @dev 设置链名称
     */
    function setChainName(uint64 _chainSelector, string memory _name) external onlyOwner {
        chainNames[_chainSelector] = _name;
    }

    /**
     * @dev 获取CCIP费用估算
     */
    function getCCIPFee(
        uint64 _destinationChainSelector,
        address _receiver,
        uint256 _auctionId,
        uint256 _bidAmount,
        address _bidTokenAddress
    ) external view returns (uint256 fee) {
        Client.EVM2AnyMessage memory evm2AnyMessage = _buildCCIPMessage(
            _receiver,
            _auctionId,
            msg.sender,
            _bidAmount,
            _bidTokenAddress
        );
        return i_router.getFee(_destinationChainSelector, evm2AnyMessage);
    }

    /**
     * @dev 提取合约中的ETH（仅所有者）
     */
    function withdraw(address _beneficiary) public onlyOwner {
        uint256 amount = address(this).balance;
        if (amount == 0) revert NothingToWithdraw();

        (bool sent, ) = _beneficiary.call{value: amount}("");
        if (!sent) revert FailedToWithdrawEth(msg.sender, _beneficiary, amount);
    }

    /**
     * @dev 提取LINK代币（仅所有者）
     */
    function withdrawToken(
        address _beneficiary,
        address _token
    ) public onlyOwner {
        uint256 amount = IERC20(_token).balanceOf(address(this));
        if (amount == 0) revert NothingToWithdraw();

        IERC20(_token).transfer(_beneficiary, amount);
    }

    /**
     * @dev 获取路由器地址
     */
    function getRouter() public view override returns (address) {
        return address(i_router);
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function onERC721Received(address, address, uint256, bytes memory) public pure override returns (bytes4) {
        return this.onERC721Received.selector;
    }

    /**
     * @dev 授权工厂合约转移NFT（仅合约所有者）
     */
    function authorizeFactoryTransfer(address _factory, address _nftContract, uint256 _tokenId) external onlyOwner {
        IERC721(_nftContract).approve(_factory, _tokenId);
    }

    // 接收ETH
    receive() external payable {}
}