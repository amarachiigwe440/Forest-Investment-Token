;; Forest Timber Rights Tokenization Protocol Smart Contract
;; A decentralized platform enabling fractional ownership of sustainable forest assets.
;; Forest landowners can tokenize their timber rights, allowing investors to purchase
;; shares and receive proportional harvest revenues upon environmental compliance verification.

;; Administrative principal with contract governance privileges
(define-constant admin-address tx-sender)

;; Geographic coordinate validation bounds expressed in micro-degrees
(define-constant max-latitude-micro-degrees 90000000)
(define-constant min-latitude-micro-degrees (- 90000000))
(define-constant max-longitude-micro-degrees 180000000)
(define-constant min-longitude-micro-degrees (- 180000000))

;; Platform operational thresholds and scoring limits
(define-constant max-environmental-score u100)
(define-constant default-user-reputation u100)
(define-constant revenue-calculation-multiplier u100)

;; Error codes for various failure scenarios
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-PARCEL-NOT-FOUND (err u101))
(define-constant ERR-RESOURCE-EXISTS (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-INSUFFICIENT-BALANCE (err u104))
(define-constant ERR-INVALID-TIMESTAMP (err u105))
(define-constant ERR-HARVEST-EXPIRED (err u106))
(define-constant ERR-HARVEST-NOT-READY (err u107))
(define-constant ERR-INVALID-COORDINATES (err u108))
(define-constant ERR-INVALID-SPECIES (err u109))
(define-constant ERR-TRANSFER-FAILED (err u110))
(define-constant ERR-INVALID-INPUT (err u111))

;; Fungible token representing fractional timber rights
(define-fungible-token timber-share-token)

;; Global state variables tracking platform metrics
(define-data-var registered-parcel-count uint u0)
(define-data-var emergency-pause-active bool false)
(define-data-var current-timber-market-price uint u1000000)

;; Primary registry storing comprehensive forest parcel data
(define-map forest-parcel-registry uint {
    landowner-address: principal,
    latitude-micro-degrees: int,
    longitude-micro-degrees: int,
    land-area-hectares: uint,
    dominant-tree-species: (string-ascii 50),
    estimated-timber-volume: uint,
    initial-planting-block: uint,
    scheduled-harvest-block: uint,
    sustainability-certificate: (string-ascii 100),
    issued-token-count: uint,
    available-token-count: uint,
    price-per-token: uint,
    environmental-verification-status: bool,
    harvest-completion-status: bool,
    additional-metadata-uri: (optional (string-ascii 256))
})

;; Token ownership ledger tracking holdings per user per parcel
(define-map token-holder-balances { 
    token-holder-address: principal, 
    forest-parcel-id: uint 
} uint)

;; Historical transaction records for transparency and auditing
(define-map parcel-transaction-log uint {
    purchaser-address: principal,
    vendor-address: principal,
    tokens-transferred: uint,
    payment-amount-stx: uint,
    transaction-block-height: uint
})

;; Environmental compliance audit documentation
(define-map environmental-audit-registry uint {
    audited-parcel-id: uint,
    actual-harvest-volume: uint,
    audit-completion-block: uint,
    certified-auditor-address: principal,
    environmental-compliance-score: uint,
    audit-report-uri: (string-ascii 256)
})

;; User account profiles with reputation and verification data
(define-map platform-user-accounts principal {
    user-reputation-score: uint,
    completed-transaction-count: uint,
    identity-verification-status: bool,
    account-creation-block: uint
})

;; Registry of authorized environmental compliance auditors
(define-map certified-auditor-registry principal bool)

;; Retrieve comprehensive details for a specific forest parcel
(define-read-only (fetch-parcel-information (parcel-identifier uint))
    (map-get? forest-parcel-registry parcel-identifier))

;; Query token holdings for a user within a specific parcel
(define-read-only (fetch-user-token-balance (user-address principal) (parcel-identifier uint))
    (default-to u0 (map-get? token-holder-balances { 
        token-holder-address: user-address, 
        forest-parcel-id: parcel-identifier 
    })))

;; Get the total number of registered forest parcels on the platform
(define-read-only (fetch-total-parcel-count)
    (var-get registered-parcel-count))

;; Check whether platform operations are currently suspended
(define-read-only (fetch-emergency-pause-status)
    (var-get emergency-pause-active))

;; Retrieve user account profile and reputation information
(define-read-only (fetch-user-account-details (user-address principal))
    (map-get? platform-user-accounts user-address))

;; Access environmental audit report for a harvested parcel
(define-read-only (fetch-environmental-audit-data (parcel-identifier uint))
    (map-get? environmental-audit-registry parcel-identifier))

;; Verify if an address is an authorized environmental auditor
(define-read-only (check-auditor-authorization (auditor-address principal))
    (default-to false (map-get? certified-auditor-registry auditor-address)))

;; Calculate total STX value for a given quantity of parcel tokens
(define-read-only (calculate-investment-value (parcel-identifier uint) (token-amount uint))
    (match (map-get? forest-parcel-registry parcel-identifier)
        parcel-data (ok (* token-amount (get price-per-token parcel-data)))
        ERR-PARCEL-NOT-FOUND
    ))

;; Determine if a forest parcel has reached its scheduled harvest date
(define-read-only (check-harvest-eligibility (parcel-identifier uint))
    (match (map-get? forest-parcel-registry parcel-identifier)
        parcel-data
        (let ((current-block-height block-height))
            (if (>= current-block-height (get scheduled-harvest-block parcel-data))
                (ok true)
                (ok false)
            )
        )
        ERR-PARCEL-NOT-FOUND
    ))

;; Validate that geographic coordinates fall within acceptable global bounds
(define-private (validate-coordinate-bounds (latitude-value int) (longitude-value int))
    (and 
        (>= latitude-value min-latitude-micro-degrees) 
        (<= latitude-value max-latitude-micro-degrees) 
        (>= longitude-value min-longitude-micro-degrees) 
        (<= longitude-value max-longitude-micro-degrees)))

;; Verify that tree species identifier is non-empty and valid
(define-private (validate-species-identifier (species-identifier (string-ascii 50)))
    (> (len species-identifier) u0))

;; Increment user transaction counter and update activity timestamp
(define-private (update-user-transaction-metrics (user-address principal))
    (let ((existing-profile (default-to
                { 
                    user-reputation-score: default-user-reputation, 
                    completed-transaction-count: u0, 
                    identity-verification-status: false, 
                    account-creation-block: block-height 
                }
                (map-get? platform-user-accounts user-address))))
        (map-set platform-user-accounts user-address (merge existing-profile {
            completed-transaction-count: (+ (get completed-transaction-count existing-profile) u1)
        }))
    ))

;; Create a new user account profile with default initial values
(define-public (create-user-account)
    (let ((registration-block-height block-height))
        (begin
            (if (is-none (map-get? platform-user-accounts tx-sender))
                (map-set platform-user-accounts tx-sender {
                    user-reputation-score: default-user-reputation,
                    completed-transaction-count: u0,
                    identity-verification-status: false,
                    account-creation-block: registration-block-height
                })
                true
            )
            (ok true)
        )
    ))

;; Register a new forest parcel with complete tokenization parameters
(define-public (register-forest-parcel
    (latitude-value int)
    (longitude-value int)
    (land-size-hectares uint)
    (tree-species-name (string-ascii 50))
    (projected-timber-volume uint)
    (planting-block-height uint)
    (harvest-block-height uint)
    (certification-details (string-ascii 100))
    (token-supply uint)
    (token-price uint)
    (metadata-uri-optional (optional (string-ascii 256))))
    (let ((next-parcel-id (+ (var-get registered-parcel-count) u1))
          (current-block-height block-height))
        
        ;; Ensure platform is not in emergency pause mode
        (asserts! (not (var-get emergency-pause-active)) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Validate geographic coordinate inputs are within acceptable range
        (asserts! (validate-coordinate-bounds latitude-value longitude-value) ERR-INVALID-COORDINATES)
        
        ;; Verify tree species name is properly formatted and non-empty
        (asserts! (validate-species-identifier tree-species-name) ERR-INVALID-SPECIES)
        
        ;; Confirm all numerical parameters are positive and valid
        (asserts! (> land-size-hectares u0) ERR-INVALID-AMOUNT)
        (asserts! (> projected-timber-volume u0) ERR-INVALID-AMOUNT)
        (asserts! (> token-supply u0) ERR-INVALID-AMOUNT)
        (asserts! (> token-price u0) ERR-INVALID-AMOUNT)
        
        ;; Verify temporal logic for planting and harvest dates
        (asserts! (> harvest-block-height current-block-height) ERR-INVALID-TIMESTAMP)
        (asserts! (> harvest-block-height planting-block-height) ERR-INVALID-TIMESTAMP)
        
        ;; Ensure sustainability certification information is provided
        (asserts! (> (len certification-details) u0) ERR-INVALID-INPUT)
        
        ;; Validate metadata URI if provided by landowner
        (if (is-some metadata-uri-optional)
            (asserts! (> (len (unwrap-panic metadata-uri-optional)) u0) ERR-INVALID-INPUT)
            true
        )

        ;; Create user account if this is first platform interaction
        (unwrap-panic (create-user-account))

        ;; Store comprehensive parcel data in registry
        (map-set forest-parcel-registry next-parcel-id {
            landowner-address: tx-sender,
            latitude-micro-degrees: latitude-value,
            longitude-micro-degrees: longitude-value,
            land-area-hectares: land-size-hectares,
            dominant-tree-species: tree-species-name,
            estimated-timber-volume: projected-timber-volume,
            initial-planting-block: planting-block-height,
            scheduled-harvest-block: harvest-block-height,
            sustainability-certificate: certification-details,
            issued-token-count: token-supply,
            available-token-count: token-supply,
            price-per-token: token-price,
            environmental-verification-status: false,
            harvest-completion-status: false,
            additional-metadata-uri: metadata-uri-optional
        })

        ;; Assign initial token allocation to registering landowner
        (map-set token-holder-balances { 
            token-holder-address: tx-sender, 
            forest-parcel-id: next-parcel-id 
        } token-supply)

        ;; Update global counter of registered parcels
        (var-set registered-parcel-count next-parcel-id)

        (ok next-parcel-id)
    ))

;; Execute token purchase transaction from parcel landowner
(define-public (execute-token-purchase (parcel-identifier uint) (desired-token-amount uint))
    (let ((parcel-data (unwrap! (map-get? forest-parcel-registry parcel-identifier) ERR-PARCEL-NOT-FOUND))
          (total-purchase-cost (* desired-token-amount (get price-per-token parcel-data)))
          (landowner-address (get landowner-address parcel-data))
          (buyer-current-balance (fetch-user-token-balance tx-sender parcel-identifier))
          (owner-current-balance (fetch-user-token-balance landowner-address parcel-identifier)))
        
        ;; Verify platform operations are not suspended
        (asserts! (not (var-get emergency-pause-active)) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Confirm purchase amount is greater than zero
        (asserts! (> desired-token-amount u0) ERR-INVALID-AMOUNT)
        
        ;; Ensure sufficient tokens remain available for purchase
        (asserts! (<= desired-token-amount (get available-token-count parcel-data)) ERR-INSUFFICIENT-BALANCE)
        
        ;; Prohibit landowner from purchasing their own tokens
        (asserts! (not (is-eq tx-sender landowner-address)) ERR-UNAUTHORIZED-ACCESS)

        ;; Initialize buyer account if not already registered
        (unwrap-panic (create-user-account))

        ;; Transfer STX payment from buyer to landowner
        (try! (stx-transfer? total-purchase-cost tx-sender landowner-address))

        ;; Credit purchased tokens to buyer's balance
        (map-set token-holder-balances { 
            token-holder-address: tx-sender, 
            forest-parcel-id: parcel-identifier 
        } (+ buyer-current-balance desired-token-amount))
        
        ;; Deduct sold tokens from landowner's balance
        (map-set token-holder-balances { 
            token-holder-address: landowner-address, 
            forest-parcel-id: parcel-identifier 
        } (- owner-current-balance desired-token-amount))

        ;; Update available token supply in parcel registry
        (map-set forest-parcel-registry parcel-identifier (merge parcel-data {
            available-token-count: (- (get available-token-count parcel-data) desired-token-amount)
        }))

        ;; Log transaction details for audit trail
        (map-set parcel-transaction-log parcel-identifier {
            purchaser-address: tx-sender,
            vendor-address: landowner-address,
            tokens-transferred: desired-token-amount,
            payment-amount-stx: total-purchase-cost,
            transaction-block-height: block-height
        })

        ;; Update transaction metrics for both participants
        (update-user-transaction-metrics tx-sender)
        (update-user-transaction-metrics landowner-address)

        (ok true)
    ))

;; Transfer tokens from one user to another on secondary market
(define-public (execute-token-transfer (recipient-address principal) (parcel-identifier uint) (transfer-token-amount uint))
    (let ((sender-current-balance (fetch-user-token-balance tx-sender parcel-identifier))
          (recipient-current-balance (fetch-user-token-balance recipient-address parcel-identifier)))
        
        ;; Confirm platform is operational and not paused
        (asserts! (not (var-get emergency-pause-active)) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Validate transfer quantity is positive
        (asserts! (> transfer-token-amount u0) ERR-INVALID-AMOUNT)
        
        ;; Verify sender has adequate token balance
        (asserts! (>= sender-current-balance transfer-token-amount) ERR-INSUFFICIENT-BALANCE)
        
        ;; Prevent transfers to self
        (asserts! (not (is-eq tx-sender recipient-address)) ERR-UNAUTHORIZED-ACCESS)

        ;; Deduct tokens from sender's holdings
        (map-set token-holder-balances { 
            token-holder-address: tx-sender, 
            forest-parcel-id: parcel-identifier 
        } (- sender-current-balance transfer-token-amount))
        
        ;; Add tokens to recipient's holdings
        (map-set token-holder-balances { 
            token-holder-address: recipient-address, 
            forest-parcel-id: parcel-identifier 
        } (+ recipient-current-balance transfer-token-amount))

        ;; Update activity metrics for sender and recipient
        (update-user-transaction-metrics tx-sender)
        (update-user-transaction-metrics recipient-address)

        (ok true)
    ))

;; Certify parcel environmental compliance by authorized auditor
(define-public (certify-environmental-compliance (parcel-identifier uint))
    (let ((parcel-data (unwrap! (map-get? forest-parcel-registry parcel-identifier) ERR-PARCEL-NOT-FOUND)))
        
        ;; Ensure parcel identifier is valid and positive
        (asserts! (> parcel-identifier u0) ERR-INVALID-INPUT)
        
        ;; Confirm caller is authorized environmental auditor
        (asserts! (check-auditor-authorization tx-sender) ERR-UNAUTHORIZED-ACCESS)

        ;; Update parcel verification status to certified
        (map-set forest-parcel-registry parcel-identifier (merge parcel-data {
            environmental-verification-status: true
        }))

        (ok true)
    ))

;; Submit comprehensive post-harvest environmental audit report
(define-public (submit-environmental-audit
    (parcel-identifier uint)
    (actual-harvested-volume uint)
    (compliance-rating uint)
    (audit-documentation-uri (string-ascii 256)))
    (let ((parcel-data (unwrap! (map-get? forest-parcel-registry parcel-identifier) ERR-PARCEL-NOT-FOUND))
          (audit-submission-block block-height))
        
        ;; Verify submitter is certified environmental auditor
        (asserts! (check-auditor-authorization tx-sender) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Confirm scheduled harvest date has passed
        (asserts! (>= audit-submission-block (get scheduled-harvest-block parcel-data)) ERR-HARVEST-NOT-READY)
        
        ;; Validate harvested volume is positive and realistic
        (asserts! (> actual-harvested-volume u0) ERR-INVALID-AMOUNT)
        
        ;; Ensure compliance score is within valid range
        (asserts! (<= compliance-rating max-environmental-score) ERR-INVALID-AMOUNT)
        
        ;; Verify audit documentation URI is provided
        (asserts! (> (len audit-documentation-uri) u0) ERR-INVALID-INPUT)

        ;; Record comprehensive audit information
        (map-set environmental-audit-registry parcel-identifier {
            audited-parcel-id: parcel-identifier,
            actual-harvest-volume: actual-harvested-volume,
            audit-completion-block: audit-submission-block,
            certified-auditor-address: tx-sender,
            environmental-compliance-score: compliance-rating,
            audit-report-uri: audit-documentation-uri
        })

        ;; Mark parcel as fully harvested and processed
        (map-set forest-parcel-registry parcel-identifier (merge parcel-data {
            harvest-completion-status: true
        }))

        (ok true)
    ))

;; Claim proportional harvest revenue based on token ownership percentage
(define-public (claim-proportional-revenue (parcel-identifier uint))
    (let ((parcel-data (unwrap! (map-get? forest-parcel-registry parcel-identifier) ERR-PARCEL-NOT-FOUND))
          (audit-data (unwrap! (map-get? environmental-audit-registry parcel-identifier) ERR-PARCEL-NOT-FOUND))
          (claimant-token-balance (fetch-user-token-balance tx-sender parcel-identifier))
          (total-issued-tokens (get issued-token-count parcel-data)))
        
        ;; Confirm harvest has been completed and audited
        (asserts! (get harvest-completion-status parcel-data) ERR-HARVEST-NOT-READY)
        
        ;; Verify claimant holds tokens for this parcel
        (asserts! (> claimant-token-balance u0) ERR-INSUFFICIENT-BALANCE)

        ;; Calculate proportional revenue distribution
        (let ((ownership-percentage-numerator (* claimant-token-balance revenue-calculation-multiplier))
              (ownership-percentage-denominator (* total-issued-tokens revenue-calculation-multiplier))
              (ownership-decimal-fraction (/ ownership-percentage-numerator ownership-percentage-denominator))
              (gross-harvest-revenue (* (get actual-harvest-volume audit-data) (var-get current-timber-market-price)))
              (claimant-revenue-share (/ (* gross-harvest-revenue ownership-decimal-fraction) revenue-calculation-multiplier)))

            ;; Distribute calculated revenue to token holder
            (try! (stx-transfer? claimant-revenue-share (as-contract tx-sender) tx-sender))

            ;; Burn claimed tokens to prevent double-claiming
            (map-set token-holder-balances { 
                token-holder-address: tx-sender, 
                forest-parcel-id: parcel-identifier 
            } u0)

            (ok claimant-revenue-share)
        )
    ))

;; Grant environmental auditor certification to new address
(define-public (grant-auditor-certification (candidate-auditor-address principal))
    (begin
        ;; Verify caller is contract administrator
        (asserts! (is-eq tx-sender admin-address) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Prevent administrator from certifying themselves
        (asserts! (not (is-eq candidate-auditor-address tx-sender)) ERR-INVALID-INPUT)
        
        ;; Add auditor to certified registry
        (map-set certified-auditor-registry candidate-auditor-address true)
        (ok true)
    ))

;; Revoke environmental auditor certification from address
(define-public (revoke-auditor-certification (auditor-address principal))
    (begin
        ;; Verify caller is contract administrator
        (asserts! (is-eq tx-sender admin-address) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Prevent administrator from revoking own certification
        (asserts! (not (is-eq auditor-address tx-sender)) ERR-INVALID-INPUT)
        
        ;; Remove auditor from certified registry
        (map-set certified-auditor-registry auditor-address false)
        (ok true)
    ))

;; Activate emergency pause to halt all platform operations
(define-public (activate-emergency-pause)
    (begin
        ;; Verify caller is contract administrator
        (asserts! (is-eq tx-sender admin-address) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Enable emergency pause state
        (var-set emergency-pause-active true)
        (ok true)
    ))

;; Deactivate emergency pause and resume normal operations
(define-public (deactivate-emergency-pause)
    (begin
        ;; Verify caller is contract administrator
        (asserts! (is-eq tx-sender admin-address) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Disable emergency pause state
        (var-set emergency-pause-active false)
        (ok true)
    ))

;; Update global timber market price for revenue calculations
(define-public (update-global-timber-price (updated-price-per-unit uint))
    (begin
        ;; Verify caller is contract administrator
        (asserts! (is-eq tx-sender admin-address) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Ensure new price is positive value
        (asserts! (> updated-price-per-unit u0) ERR-INVALID-AMOUNT)
        
        ;; Update market price variable
        (var-set current-timber-market-price updated-price-per-unit)
        (ok true)
    ))

;; Update additional metadata URI for existing parcel
(define-public (update-parcel-metadata (parcel-identifier uint) (updated-metadata-uri (string-ascii 256)))
    (let ((parcel-data (unwrap! (map-get? forest-parcel-registry parcel-identifier) ERR-PARCEL-NOT-FOUND)))
        ;; Verify caller is parcel landowner
        (asserts! (is-eq tx-sender (get landowner-address parcel-data)) ERR-UNAUTHORIZED-ACCESS)
        
        ;; Ensure metadata URI is non-empty
        (asserts! (> (len updated-metadata-uri) u0) ERR-INVALID-INPUT)

        ;; Update parcel metadata reference
        (map-set forest-parcel-registry parcel-identifier (merge parcel-data {
            additional-metadata-uri: (some updated-metadata-uri)
        }))

        (ok true)
    ))