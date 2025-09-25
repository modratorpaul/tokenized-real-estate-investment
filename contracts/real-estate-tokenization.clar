;; Real Estate Tokenization Smart Contract
;; Fractional real estate investment platform with automated rental distribution

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u401))
(define-constant err-property-not-found (err u402))
(define-constant err-insufficient-funds (err u403))
(define-constant err-property-already-exists (err u404))
(define-constant err-tokens-not-available (err u405))
(define-constant err-invalid-amount (err u406))
(define-constant err-not-token-holder (err u407))
(define-constant err-property-not-active (err u408))
(define-constant err-transfer-failed (err u409))
(define-constant err-insufficient-tokens (err u410))
(define-constant err-rental-already-distributed (err u411))
(define-constant err-no-rental-income (err u412))

;; Data Variables
(define-data-var property-counter uint u0)
(define-data-var platform-fee-rate uint u200) ;; 2% platform fee
(define-data-var min-investment uint u1000000) ;; 1 STX minimum
(define-data-var property-manager principal contract-owner)

;; Property Status Constants
(define-constant PROPERTY-PENDING u1)
(define-constant PROPERTY-ACTIVE u2)
(define-constant PROPERTY-SOLD u3)
(define-constant PROPERTY-INACTIVE u4)

;; Data Maps
(define-map properties
    uint
    {
        property-id: uint,
        name: (string-ascii 100),
        description: (string-ascii 500),
        location: (string-ascii 200),
        property-type: (string-ascii 50),
        total-value: uint,
        total-tokens: uint,
        available-tokens: uint,
        token-price: uint,
        owner: principal,
        status: uint,
        created-at: uint,
        rental-yield-rate: uint, ;; Annual yield in basis points
        property-documents-hash: (string-ascii 64)
    }
)

(define-map token-holdings
    { property-id: uint, holder: principal }
    {
        tokens: uint,
        purchase-price: uint,
        purchase-date: uint
    }
)

(define-map property-holders
    uint
    (list 1000 principal)
)

(define-map user-properties
    principal
    (list 100 uint)
)

(define-map rental-distributions
    { property-id: uint, period: uint }
    {
        total-rental: uint,
        distribution-date: uint,
        distributed: bool,
        period-start: uint,
        period-end: uint
    }
)

(define-map user-rental-claims
    { property-id: uint, holder: principal, period: uint }
    {
        amount: uint,
        claimed: bool,
        claim-date: uint
    }
)

(define-map property-governance
    uint
    {
        active-proposals: uint,
        total-votes: uint,
        governance-threshold: uint ;; Percentage needed for decisions
    }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender contract-owner)
)

(define-private (is-property-manager)
    (is-eq tx-sender (var-get property-manager))
)

(define-private (is-property-owner (property-id uint))
    (match (map-get? properties property-id)
        property-data (is-eq tx-sender (get owner property-data))
        false
    )
)

;; Utility Functions
(define-private (calculate-ownership-percentage (tokens uint) (total-tokens uint))
    (if (> total-tokens u0)
        (/ (* tokens u10000) total-tokens)
        u0
    )
)

(define-private (calculate-rental-share (tokens uint) (total-rental uint) (total-tokens uint))
    (if (> total-tokens u0)
        (/ (* tokens total-rental) total-tokens)
        u0
    )
)

(define-private (add-to-property-holders (property-id uint) (holder principal))
    (let ((current-holders (default-to (list) (map-get? property-holders property-id))))
        (if (is-none (index-of current-holders holder))
            (map-set property-holders property-id 
                (unwrap-panic (as-max-len? (append current-holders holder) u1000))
            )
            true
        )
    )
)

(define-private (add-to-user-properties (user principal) (property-id uint))
    (let ((current-properties (default-to (list) (map-get? user-properties user))))
        (if (is-none (index-of current-properties property-id))
            (map-set user-properties user 
                (unwrap-panic (as-max-len? (append current-properties property-id) u100))
            )
            true
        )
    )
)

;; Public Functions

;; Register a new property for tokenization
(define-public (register-property 
    (name (string-ascii 100))
    (description (string-ascii 500))
    (location (string-ascii 200))
    (property-type (string-ascii 50))
    (total-value uint)
    (total-tokens uint)
    (rental-yield-rate uint)
    (property-documents-hash (string-ascii 64))
)
    (let (
        (property-id (+ (var-get property-counter) u1))
        (token-price (/ total-value total-tokens))
    )
        (asserts! (or (is-contract-owner) (is-property-manager)) err-not-authorized)
        (asserts! (> total-value u0) err-invalid-amount)
        (asserts! (> total-tokens u0) err-invalid-amount)
        
        (map-set properties property-id {
            property-id: property-id,
            name: name,
            description: description,
            location: location,
            property-type: property-type,
            total-value: total-value,
            total-tokens: total-tokens,
            available-tokens: total-tokens,
            token-price: token-price,
            owner: tx-sender,
            status: PROPERTY-PENDING,
            created-at: stacks-block-height,
            rental-yield-rate: rental-yield-rate,
            property-documents-hash: property-documents-hash
        })
        
        (map-set property-governance property-id {
            active-proposals: u0,
            total-votes: u0,
            governance-threshold: u5100 ;; 51% threshold
        })
        
        (var-set property-counter property-id)
        (ok property-id)
    )
)

;; Activate property for investment
(define-public (activate-property (property-id uint))
    (let (
        (property-data (unwrap! (map-get? properties property-id) err-property-not-found))
    )
        (asserts! (is-property-owner property-id) err-not-authorized)
        (asserts! (is-eq (get status property-data) PROPERTY-PENDING) err-property-not-active)
        
        (map-set properties property-id 
            (merge property-data { status: PROPERTY-ACTIVE })
        )
        (ok true)
    )
)

;; Purchase property tokens
(define-public (purchase-tokens (property-id uint) (token-amount uint))
    (let (
        (property-data (unwrap! (map-get? properties property-id) err-property-not-found))
        (total-cost (* token-amount (get token-price property-data)))
        (platform-fee (/ (* total-cost (var-get platform-fee-rate)) u10000))
        (net-cost (+ total-cost platform-fee))
        (current-holding (default-to { tokens: u0, purchase-price: u0, purchase-date: u0 }
                                    (map-get? token-holdings { property-id: property-id, holder: tx-sender })))
    )
        (asserts! (is-eq (get status property-data) PROPERTY-ACTIVE) err-property-not-active)
        (asserts! (>= (get available-tokens property-data) token-amount) err-tokens-not-available)
        (asserts! (>= net-cost (var-get min-investment)) err-invalid-amount)
        
        ;; Transfer STX from buyer
        (try! (stx-transfer? net-cost tx-sender (as-contract tx-sender)))
        
        ;; Update property data
        (map-set properties property-id 
            (merge property-data {
                available-tokens: (- (get available-tokens property-data) token-amount)
            })
        )
        
        ;; Update token holdings
        (map-set token-holdings 
            { property-id: property-id, holder: tx-sender }
            {
                tokens: (+ (get tokens current-holding) token-amount),
                purchase-price: (+ (get purchase-price current-holding) total-cost),
                purchase-date: stacks-block-height
            }
        )
        
        ;; Update holders and user properties
        (add-to-property-holders property-id tx-sender)
        (add-to-user-properties tx-sender property-id)
        
        (ok token-amount)
    )
)

;; Transfer tokens between users
(define-public (transfer-tokens (property-id uint) (recipient principal) (token-amount uint))
    (let (
        (sender-holding (unwrap! (map-get? token-holdings { property-id: property-id, holder: tx-sender }) 
                                err-not-token-holder))
        (recipient-holding (default-to { tokens: u0, purchase-price: u0, purchase-date: u0 }
                                      (map-get? token-holdings { property-id: property-id, holder: recipient })))
        (property-data (unwrap! (map-get? properties property-id) err-property-not-found))
        (avg-price (/ (get purchase-price sender-holding) (get tokens sender-holding)))
        (transfer-value (* token-amount avg-price))
    )
        (asserts! (>= (get tokens sender-holding) token-amount) err-insufficient-tokens)
        
        ;; Update sender holdings
        (map-set token-holdings 
            { property-id: property-id, holder: tx-sender }
            {
                tokens: (- (get tokens sender-holding) token-amount),
                purchase-price: (- (get purchase-price sender-holding) transfer-value),
                purchase-date: (get purchase-date sender-holding)
            }
        )
        
        ;; Update recipient holdings
        (map-set token-holdings 
            { property-id: property-id, holder: recipient }
            {
                tokens: (+ (get tokens recipient-holding) token-amount),
                purchase-price: (+ (get purchase-price recipient-holding) transfer-value),
                purchase-date: stacks-block-height
            }
        )
        
        ;; Add recipient to holders if new
        (add-to-property-holders property-id recipient)
        (add-to-user-properties recipient property-id)
        
        (ok true)
    )
)

;; Distribute rental income for a period
(define-public (distribute-rental (property-id uint) (period uint) (total-rental uint))
    (let (
        (property-data (unwrap! (map-get? properties property-id) err-property-not-found))
        (existing-distribution (map-get? rental-distributions { property-id: property-id, period: period }))
    )
        (asserts! (is-property-owner property-id) err-not-authorized)
        (asserts! (> total-rental u0) err-invalid-amount)
        (asserts! (is-none existing-distribution) err-rental-already-distributed)
        
        (map-set rental-distributions 
            { property-id: property-id, period: period }
            {
                total-rental: total-rental,
                distribution-date: stacks-block-height,
                distributed: false,
                period-start: (- stacks-block-height u720), ;; ~30 days ago
                period-end: stacks-block-height
            }
        )
        
        (ok true)
    )
)

;; Claim rental income for a specific period
(define-public (claim-rental-income (property-id uint) (period uint))
    (let (
        (property-data (unwrap! (map-get? properties property-id) err-property-not-found))
        (distribution-data (unwrap! (map-get? rental-distributions { property-id: property-id, period: period }) 
                                   err-no-rental-income))
        (holder-data (unwrap! (map-get? token-holdings { property-id: property-id, holder: tx-sender }) 
                             err-not-token-holder))
        (existing-claim (map-get? user-rental-claims { property-id: property-id, holder: tx-sender, period: period }))
        (rental-share (calculate-rental-share (get tokens holder-data) 
                                             (get total-rental distribution-data) 
                                             (get total-tokens property-data)))
        (platform-fee (/ (* rental-share (var-get platform-fee-rate)) u10000))
        (net-rental (- rental-share platform-fee))
    )
        (asserts! (is-none existing-claim) err-rental-already-distributed)
        (asserts! (> (get tokens holder-data) u0) err-not-token-holder)
        (asserts! (> rental-share u0) err-no-rental-income)
        
        ;; Record the claim
        (map-set user-rental-claims 
            { property-id: property-id, holder: tx-sender, period: period }
            {
                amount: net-rental,
                claimed: true,
                claim-date: stacks-block-height
            }
        )
        
        ;; Transfer rental income
        (as-contract (stx-transfer? net-rental tx-sender tx-sender))
    )
)

;; Update property manager (owner only)
(define-public (set-property-manager (new-manager principal))
    (begin
        (asserts! (is-contract-owner) err-not-authorized)
        (var-set property-manager new-manager)
        (ok true)
    )
)

;; Read-only Functions

;; Get property information
(define-read-only (get-property-info (property-id uint))
    (map-get? properties property-id)
)

;; Get token balance for a holder
(define-read-only (get-token-balance (property-id uint) (holder principal))
    (match (map-get? token-holdings { property-id: property-id, holder: holder })
        holding-data (some (get tokens holding-data))
        none
    )
)

;; Get ownership percentage
(define-read-only (get-ownership-percentage (property-id uint) (holder principal))
    (match (map-get? properties property-id)
        property-data
        (match (map-get? token-holdings { property-id: property-id, holder: holder })
            holding-data (some (calculate-ownership-percentage (get tokens holding-data) (get total-tokens property-data)))
            none
        )
        none
    )
)

;; Get rental distribution info
(define-read-only (get-rental-distribution (property-id uint) (period uint))
    (map-get? rental-distributions { property-id: property-id, period: period })
)

;; Get user's rental claim status
(define-read-only (get-rental-claim-status (property-id uint) (holder principal) (period uint))
    (map-get? user-rental-claims { property-id: property-id, holder: holder, period: period })
)

;; Get property holders list
(define-read-only (get-property-holders (property-id uint))
    (default-to (list) (map-get? property-holders property-id))
)

;; Get user's properties
(define-read-only (get-user-properties (user principal))
    (default-to (list) (map-get? user-properties user))
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-properties: (var-get property-counter),
        platform-fee-rate: (var-get platform-fee-rate),
        min-investment: (var-get min-investment),
        property-manager: (var-get property-manager)
    }
)

;; title: real-estate-tokenization
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

