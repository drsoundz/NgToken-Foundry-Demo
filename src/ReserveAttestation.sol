//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

/**
 * @title ReserveAttestation
 * @author Eze Blessed.C
 * @notice records and tracks all reserve attestation with proofs
 * @dev maintains imutable records of all reserve claims. This contract is a ledger of all reserve attestation.
 * 
 */
contract ReserveAttestation is AccessControl {
    /*//////////////////////////////////////////////////////////////
                            ROLE DEFINITION
    //////////////////////////////////////////////////////////////*/
    bytes32 public constant ATTESTOR_ROLE = keccak256("ATTESTOR_ROLE");

    /*//////////////////////////////////////////////////////////////
                            STRUCTS
    //////////////////////////////////////////////////////////////*/
    struct Attestation {
        uint256 id;
        uint256 reserveAmount;
        uint256 timestamp;
        address attestor;
        bytes32 proofHash;
        string dataSource;
        bool disputed;
        string disputeReason;
        bool isActive;
    }
    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    mapping (uint256 => Attestation) public attestations;
    uint256 public nextAttestationId;
    uint256 public activeAttestationId;
    uint256 public totalAttestations;
    uint256 public totalDisputes;
    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/
    event AttestationRecorded(uint256 indexed id, uint256 reserveAmount, address indexed attestor, string dataSource, uint256 timestamp);
    event AttestationDisputed(uint256 indexed id, address indexed disputer, string reason, uint256 timestamp);
    event AttestationSuperseded(uint256 indexed oldId, uint256 indexed newId, uint256 timestamp);
    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    constructor (address admin) {
        require(admin != address(0), "Admin address cannot be zero");
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ATTESTOR_ROLE, admin);
        nextAttestationId = 1; // Start IDs from 1 for better readability
        totalAttestations = 0;
        totalDisputes = 0;
    }
    /*//////////////////////////////////////////////////////////////
                        ATTESTATION FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice creates a new reserve attestation record
     * @param reserveAmount the amount of reserve being attested to
     * @param proofHash IPFS hash of proof documents supporting the attestation
     * @param dataSource a string describing the source of the reserve data
     * @return id the unique ID of the created attestation
     */
    function attestReserve (
        uint256 reserveAmount, 
        bytes32 proofHash, 
        string calldata dataSource
    ) external onlyRole(ATTESTOR_ROLE) returns (uint256 id) {
        require(reserveAmount > 0, "Reserve amount must be greater than zero");
        require(bytes(dataSource).length > 0, "Data source cannot be empty");
        require(proofHash != bytes32(0), "Proof hash cannot be zero");

        id = nextAttestationId++;
        attestations[id] = Attestation({
            id: id,
            reserveAmount: reserveAmount,
            timestamp: block.timestamp,
            attestor: msg.sender,
            proofHash: proofHash,
            dataSource: dataSource,
            disputed: false,
            disputeReason: "",
            isActive: true
        });

        if (activeAttestationId != 0) {
            attestations[activeAttestationId].isActive = false;
            emit AttestationSuperseded(activeAttestationId, id, block.timestamp);
        }

        activeAttestationId = id;
        totalAttestations++;

        emit AttestationRecorded(id, reserveAmount, msg.sender, dataSource, block.timestamp);
    }

    /**
     * @notice disputes an existing attestation record
     * @param attestationId the ID of the attestation to dispute
     * @param reason a string describing the reason for the dispute
     */
    function disputeAttestation(uint256 attestationId, string calldata reason) external {
        require(attestationId > 0 && attestationId < nextAttestationId, "Invalid attestation ID");
        require(!attestations[attestationId].disputed, "Attestation already disputed");
        require(bytes(reason).length > 0, "Dispute reason cannot be empty");

        attestations[attestationId].disputed = true;
        attestations[attestationId].disputeReason = reason;
        totalDisputes++;

        emit AttestationDisputed(attestationId, msg.sender, reason, block.timestamp);
    }
    /*//////////////////////////////////////////////////////////////
                        QUERY FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice gets teh latest active attestaion
     * @return attestation The current active attestation 
     */
    function getLatestAttestation() external view returns (Attestation memory attestation) {
        require(activeAttestationId != 0, "No active attestation");
        attestation = attestations[activeAttestationId];
        return attestation;
    } 

    /**
     * @notice gets an attestation by its ID
     * @param attestationId the ID of the attestation to retrieve
     * @return attestation The attestation record with the specified ID
     */
    function getAttestationById(uint256 attestationId) external view returns (Attestation memory attestation) {
        require(attestationId > 0 && attestationId < nextAttestationId, "Invalid attestation ID");
        attestation = attestations[attestationId];
        return attestation;
    }

    /**
     * @notice gets attestation by a specific attestor address
     * @param attestor the address of the attestor whose attestations to retrieve
     * @return results An array of attestation records created by the specified attestor
     */
    function getAttestationsByAttestor(address attestor) external view returns (Attestation[] memory results) {
        require(attestor != address(0), "Attestor address cannot be zero");
        uint256 count = 0;
        for (uint256 i = 1; i < nextAttestationId; i++) {
            if (attestations[i].attestor == attestor) {
                count++;
            }
        }

        results = new Attestation[](count);
        uint256 index = 0;
        for (uint256 i = 1; i < nextAttestationId; i++) {
            if (attestations[i].attestor == attestor) {
                results[index++] = attestations[i];
            }
        }
        return results;
    }

    function getStatistics() external view returns (uint256 total, uint256 active, uint256 disputed) {
        total = totalAttestations;
        active = activeAttestationId != 0 ? 1 : 0;
        disputed = totalDisputes;
    }
}