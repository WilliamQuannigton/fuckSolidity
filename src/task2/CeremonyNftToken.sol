// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";

contract CeremonyNftToken is ERC721, Ownable, Initializable, UUPSUpgradeable {
    error Nft__TokenUriNotFound();

    constructor() ERC721("CeremonyNftToken", "CNT") Ownable(msg.sender) {}
    mapping(uint256 tokenId => string tokenURI) public tokenURIs;
    uint256 public tokenCounter;

    function initialize() public initializer {
        tokenCounter = 0;
    }

    function mint(address to, string calldata uri) external onlyOwner {
        require(address(to) != address(0), "Invalid address");
        uint256 tokenId = tokenCounter;
        _safeMint(to, tokenId);
        tokenURIs[tokenId] = uri;
        tokenCounter++;
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        if (bytes(tokenURIs[tokenId]).length == 0) {
            revert Nft__TokenUriNotFound();
        }
        return tokenURIs[tokenId];
    }

    function getTokenCounter() public view returns (uint256) {
        return tokenCounter;
    }    

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}
}