// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

/// @title HookMiner
/// @notice Mines CREATE2 salts to find a hook address whose low bits encode the required permissions.
library HookMiner {
    /// @notice Find a salt that produces an address with the required flag bits set.
    /// @param deployer The address that will deploy the contract via CREATE2.
    /// @param requiredFlags The low 14 bits that must be set in the deployed address.
    /// @param creationCode The contract creation code (including constructor args).
    /// @return salt The salt that produces a matching address.
    /// @return hookAddress The resulting address.
    function find(address deployer, uint160 requiredFlags, bytes memory creationCode)
        internal
        pure
        returns (uint256 salt, address hookAddress)
    {
        bytes32 initCodeHash = keccak256(creationCode);
        uint160 mask = (1 << 14) - 1; // low 14 bits

        for (salt = 0; salt < 100_000; salt++) {
            hookAddress = _computeCreate2(deployer, salt, initCodeHash);
            if (uint160(hookAddress) & mask == requiredFlags) {
                return (salt, hookAddress);
            }
        }

        revert("HookMiner: could not find salt");
    }

    function _computeCreate2(address deployer, uint256 salt, bytes32 initCodeHash)
        private
        pure
        returns (address)
    {
        return address(
            uint160(
                uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, bytes32(salt), initCodeHash)))
            )
        );
    }
}
