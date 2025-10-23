;; Biodiversity Credit Trading Market
;; Issues biodiversity credits, tracks conservation impact through satellite data, manages trading

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-credits (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-price (err u106))
(define-constant err-order-not-found (err u107))
(define-constant err-invalid-project (err u108))

;; Data Variables
(define-data-var project-id-nonce uint u0)
(define-data-var credit-id-nonce uint u0)
(define-data-var order-id-nonce uint u0)
(define-data-var total-credits-issued uint u0)
(define-data-var total-credits-retired uint u0)

;; Data Maps
(define-map conservation-projects
    uint
    {
        owner: principal,
        name: (string-ascii 100),
        description: (string-utf8 500),
        location: (string-ascii 100),
        total-credits-issued: uint,
        verified: bool,
        active: bool
    }
)

(define-map project-credits
    { project-id: uint, credit-batch-id: uint }
    {
        amount: uint,
        issued-at: uint,
        satellite-data-hash: (string-ascii 64),
        impact-score: uint,
        retired: uint
    }
)

(define-map user-credit-balances
    { user: principal, project-id: uint }
    uint
)

(define-map trade-orders
    uint
    {
        seller: principal,
        project-id: uint,
        amount: uint,
        price-per-credit: uint,
        filled: uint,
        active: bool,
        created-at: uint
    }
)

(define-map project-verifiers
    principal
    bool
)

(define-map satellite-data-records
    (string-ascii 64)
    {
        project-id: uint,
        timestamp: uint,
        verified: bool,
        verifier: principal
    }
)

;; Private Functions
(define-private (is-project-owner (project-id uint) (user principal))
    (match (map-get? conservation-projects project-id)
        project (is-eq (get owner project) user)
        false
    )
)

(define-private (is-verifier (user principal))
    (default-to false (map-get? project-verifiers user))
)

;; Public Functions - Project Management

(define-public (register-project (name (string-ascii 100)) 
                                 (description (string-utf8 500))
                                 (location (string-ascii 100)))
    (let
        (
            (new-project-id (+ (var-get project-id-nonce) u1))
        )
        (asserts! (> (len name) u0) err-invalid-amount)
        (map-set conservation-projects new-project-id
            {
                owner: tx-sender,
                name: name,
                description: description,
                location: location,
                total-credits-issued: u0,
                verified: false,
                active: true
            }
        )
        (var-set project-id-nonce new-project-id)
        (ok new-project-id)
    )
)

(define-public (verify-project (project-id uint))
    (let
        (
            (project (unwrap! (map-get? conservation-projects project-id) err-not-found))
        )
        (asserts! (is-verifier tx-sender) err-unauthorized)
        (map-set conservation-projects project-id
            (merge project { verified: true })
        )
        (ok true)
    )
)

(define-public (add-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set project-verifiers verifier true))
    )
)

;; Public Functions - Credit Issuance

(define-public (issue-credits (project-id uint) 
                              (amount uint) 
                              (satellite-data-hash (string-ascii 64))
                              (impact-score uint))
    (let
        (
            (project (unwrap! (map-get? conservation-projects project-id) err-not-found))
            (new-batch-id (+ (var-get credit-id-nonce) u1))
            (current-balance (default-to u0 (map-get? user-credit-balances { user: tx-sender, project-id: project-id })))
        )
        (asserts! (is-project-owner project-id tx-sender) err-unauthorized)
        (asserts! (get verified project) err-invalid-project)
        (asserts! (get active project) err-invalid-project)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (> impact-score u0) err-invalid-amount)
        
        ;; Record satellite data
        (map-set satellite-data-records satellite-data-hash
            {
                project-id: project-id,
                timestamp: block-height,
                verified: false,
                verifier: contract-owner
            }
        )
        
        ;; Create credit batch
        (map-set project-credits { project-id: project-id, credit-batch-id: new-batch-id }
            {
                amount: amount,
                issued-at: block-height,
                satellite-data-hash: satellite-data-hash,
                impact-score: impact-score,
                retired: u0
            }
        )
        
        ;; Update balances
        (map-set user-credit-balances 
            { user: tx-sender, project-id: project-id }
            (+ current-balance amount)
        )
        
        ;; Update project stats
        (map-set conservation-projects project-id
            (merge project { total-credits-issued: (+ (get total-credits-issued project) amount) })
        )
        
        (var-set credit-id-nonce new-batch-id)
        (var-set total-credits-issued (+ (var-get total-credits-issued) amount))
        (ok new-batch-id)
    )
)

(define-public (verify-satellite-data (data-hash (string-ascii 64)))
    (let
        (
            (data-record (unwrap! (map-get? satellite-data-records data-hash) err-not-found))
        )
        (asserts! (is-verifier tx-sender) err-unauthorized)
        (map-set satellite-data-records data-hash
            (merge data-record { verified: true, verifier: tx-sender })
        )
        (ok true)
    )
)

;; Public Functions - Trading

(define-public (create-trade-order (project-id uint) 
                                   (amount uint) 
                                   (price-per-credit uint))
    (let
        (
            (new-order-id (+ (var-get order-id-nonce) u1))
            (seller-balance (default-to u0 (map-get? user-credit-balances { user: tx-sender, project-id: project-id })))
        )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (> price-per-credit u0) err-invalid-price)
        (asserts! (>= seller-balance amount) err-insufficient-credits)
        
        (map-set trade-orders new-order-id
            {
                seller: tx-sender,
                project-id: project-id,
                amount: amount,
                price-per-credit: price-per-credit,
                filled: u0,
                active: true,
                created-at: block-height
            }
        )
        
        ;; Lock seller's credits
        (map-set user-credit-balances 
            { user: tx-sender, project-id: project-id }
            (- seller-balance amount)
        )
        
        (var-set order-id-nonce new-order-id)
        (ok new-order-id)
    )
)

(define-public (fill-trade-order (order-id uint) (fill-amount uint))
    (let
        (
            (order (unwrap! (map-get? trade-orders order-id) err-order-not-found))
            (available-amount (- (get amount order) (get filled order)))
            (total-price (* fill-amount (get price-per-credit order)))
            (buyer-balance (default-to u0 (map-get? user-credit-balances { user: tx-sender, project-id: (get project-id order) })))
        )
        (asserts! (get active order) err-order-not-found)
        (asserts! (> fill-amount u0) err-invalid-amount)
        (asserts! (<= fill-amount available-amount) err-invalid-amount)
        
        ;; Transfer STX from buyer to seller
        (try! (stx-transfer? total-price tx-sender (get seller order)))
        
        ;; Transfer credits to buyer
        (map-set user-credit-balances 
            { user: tx-sender, project-id: (get project-id order) }
            (+ buyer-balance fill-amount)
        )
        
        ;; Update order
        (let
            (
                (new-filled (+ (get filled order) fill-amount))
            )
            (map-set trade-orders order-id
                (merge order { 
                    filled: new-filled,
                    active: (< new-filled (get amount order))
                })
            )
        )
        
        (ok true)
    )
)

(define-public (cancel-trade-order (order-id uint))
    (let
        (
            (order (unwrap! (map-get? trade-orders order-id) err-order-not-found))
            (unfilled-amount (- (get amount order) (get filled order)))
            (seller-balance (default-to u0 (map-get? user-credit-balances { user: tx-sender, project-id: (get project-id order) })))
        )
        (asserts! (is-eq tx-sender (get seller order)) err-unauthorized)
        (asserts! (get active order) err-order-not-found)
        
        ;; Return locked credits to seller
        (map-set user-credit-balances 
            { user: tx-sender, project-id: (get project-id order) }
            (+ seller-balance unfilled-amount)
        )
        
        ;; Deactivate order
        (map-set trade-orders order-id
            (merge order { active: false })
        )
        
        (ok true)
    )
)

;; Public Functions - Credit Management

(define-public (transfer-credits (recipient principal) 
                                 (project-id uint) 
                                 (amount uint))
    (let
        (
            (sender-balance (default-to u0 (map-get? user-credit-balances { user: tx-sender, project-id: project-id })))
            (recipient-balance (default-to u0 (map-get? user-credit-balances { user: recipient, project-id: project-id })))
        )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= sender-balance amount) err-insufficient-credits)
        
        (map-set user-credit-balances 
            { user: tx-sender, project-id: project-id }
            (- sender-balance amount)
        )
        
        (map-set user-credit-balances 
            { user: recipient, project-id: project-id }
            (+ recipient-balance amount)
        )
        
        (ok true)
    )
)

(define-public (retire-credits (project-id uint) (amount uint))
    (let
        (
            (user-balance (default-to u0 (map-get? user-credit-balances { user: tx-sender, project-id: project-id })))
        )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= user-balance amount) err-insufficient-credits)
        
        (map-set user-credit-balances 
            { user: tx-sender, project-id: project-id }
            (- user-balance amount)
        )
        
        (var-set total-credits-retired (+ (var-get total-credits-retired) amount))
        (ok true)
    )
)

;; Read-only Functions

(define-read-only (get-project-details (project-id uint))
    (ok (map-get? conservation-projects project-id))
)

(define-read-only (get-credit-balance (user principal) (project-id uint))
    (ok (default-to u0 (map-get? user-credit-balances { user: user, project-id: project-id })))
)

(define-read-only (get-trade-order (order-id uint))
    (ok (map-get? trade-orders order-id))
)

(define-read-only (get-satellite-data (data-hash (string-ascii 64)))
    (ok (map-get? satellite-data-records data-hash))
)

(define-read-only (get-total-credits-issued)
    (ok (var-get total-credits-issued))
)

(define-read-only (get-total-credits-retired)
    (ok (var-get total-credits-retired))
)

(define-read-only (get-project-credits (project-id uint) (batch-id uint))
    (ok (map-get? project-credits { project-id: project-id, credit-batch-id: batch-id }))
)

