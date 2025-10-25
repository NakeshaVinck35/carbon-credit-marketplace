;; Marketplace Contract
;; Facilitates buying and selling of carbon credits with transparent pricing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-order-not-found (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-invalid-price (err u204))
(define-constant err-order-inactive (err u205))
(define-constant err-insufficient-balance (err u206))
(define-constant err-cannot-fill-own-order (err u207))
(define-constant err-already-retired (err u208))
(define-constant err-credit-not-found (err u209))
(define-constant err-invalid-quantity (err u210))

;; Data Variables
(define-data-var order-id-nonce uint u0)
(define-data-var total-volume-traded uint u0)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% = 250 basis points

;; Data Maps
(define-map orders
    { order-id: uint }
    {
        seller: principal,
        project-id: uint,
        quantity: uint,
        price-per-credit: uint,
        remaining-quantity: uint,
        created-at: uint,
        active: bool,
        order-type: (string-ascii 10)
    }
)

(define-map trades
    { trade-id: uint }
    {
        order-id: uint,
        buyer: principal,
        seller: principal,
        project-id: uint,
        quantity: uint,
        price-per-credit: uint,
        total-price: uint,
        traded-at: uint
    }
)

(define-map retired-credits
    { owner: principal, project-id: uint, retirement-id: uint }
    {
        amount: uint,
        reason: (string-ascii 200),
        retired-at: uint,
        retirement-certificate: (string-ascii 100)
    }
)

(define-map user-balances
    { owner: principal, project-id: uint }
    { balance: uint }
)

(define-map project-market-data
    { project-id: uint }
    {
        total-listed: uint,
        last-trade-price: uint,
        total-traded: uint,
        active-orders: uint
    }
)

(define-data-var trade-id-nonce uint u0)
(define-data-var retirement-id-nonce uint u0)

;; Order Management Functions
(define-public (create-sell-order 
    (project-id uint)
    (quantity uint)
    (price-per-credit uint))
    (let
        (
            (new-order-id (+ (var-get order-id-nonce) u1))
            (user-balance (default-to u0 
                (get balance (map-get? user-balances 
                    { owner: tx-sender, project-id: project-id }))))
            (market-data (default-to 
                { total-listed: u0, last-trade-price: u0, total-traded: u0, active-orders: u0 }
                (map-get? project-market-data { project-id: project-id })))
        )
        (asserts! (> quantity u0) err-invalid-quantity)
        (asserts! (> price-per-credit u0) err-invalid-price)
        (asserts! (>= user-balance quantity) err-insufficient-balance)
        
        (map-set orders
            { order-id: new-order-id }
            {
                seller: tx-sender,
                project-id: project-id,
                quantity: quantity,
                price-per-credit: price-per-credit,
                remaining-quantity: quantity,
                created-at: stacks-block-height,
                active: true,
                order-type: "sell"
            }
        )
        
        (map-set user-balances
            { owner: tx-sender, project-id: project-id }
            { balance: (- user-balance quantity) }
        )
        
        (map-set project-market-data
            { project-id: project-id }
            (merge market-data {
                total-listed: (+ (get total-listed market-data) quantity),
                active-orders: (+ (get active-orders market-data) u1)
            })
        )
        
        (var-set order-id-nonce new-order-id)
        (ok new-order-id)
    )
)

(define-public (cancel-order (order-id uint))
    (let
        (
            (order (unwrap! (map-get? orders { order-id: order-id }) err-order-not-found))
            (user-balance (default-to u0 
                (get balance (map-get? user-balances 
                    { owner: tx-sender, project-id: (get project-id order) }))))
            (market-data (default-to 
                { total-listed: u0, last-trade-price: u0, total-traded: u0, active-orders: u0 }
                (map-get? project-market-data { project-id: (get project-id order) })))
        )
        (asserts! (is-eq tx-sender (get seller order)) err-not-authorized)
        (asserts! (get active order) err-order-inactive)
        
        (map-set orders
            { order-id: order-id }
            (merge order { active: false })
        )
        
        (map-set user-balances
            { owner: tx-sender, project-id: (get project-id order) }
            { balance: (+ user-balance (get remaining-quantity order)) }
        )
        
        (map-set project-market-data
            { project-id: (get project-id order) }
            (merge market-data {
                total-listed: (- (get total-listed market-data) (get remaining-quantity order)),
                active-orders: (- (get active-orders market-data) u1)
            })
        )
        
        (ok true)
    )
)

;; Trading Functions
(define-public (fill-order (order-id uint) (quantity uint))
    (let
        (
            (order (unwrap! (map-get? orders { order-id: order-id }) err-order-not-found))
            (new-trade-id (+ (var-get trade-id-nonce) u1))
            (total-price (* quantity (get price-per-credit order)))
            (buyer-balance (default-to u0 
                (get balance (map-get? user-balances 
                    { owner: tx-sender, project-id: (get project-id order) }))))
            (market-data (default-to 
                { total-listed: u0, last-trade-price: u0, total-traded: u0, active-orders: u0 }
                (map-get? project-market-data { project-id: (get project-id order) })))
        )
        (asserts! (get active order) err-order-inactive)
        (asserts! (not (is-eq tx-sender (get seller order))) err-cannot-fill-own-order)
        (asserts! (<= quantity (get remaining-quantity order)) err-invalid-quantity)
        (asserts! (> quantity u0) err-invalid-quantity)
        
        (map-set trades
            { trade-id: new-trade-id }
            {
                order-id: order-id,
                buyer: tx-sender,
                seller: (get seller order),
                project-id: (get project-id order),
                quantity: quantity,
                price-per-credit: (get price-per-credit order),
                total-price: total-price,
                traded-at: stacks-block-height
            }
        )
        
        (map-set user-balances
            { owner: tx-sender, project-id: (get project-id order) }
            { balance: (+ buyer-balance quantity) }
        )
        
        (let
            (
                (new-remaining (- (get remaining-quantity order) quantity))
            )
            (map-set orders
                { order-id: order-id }
                (merge order {
                    remaining-quantity: new-remaining,
                    active: (> new-remaining u0)
                })
            )
            
            (map-set project-market-data
                { project-id: (get project-id order) }
                (merge market-data {
                    last-trade-price: (get price-per-credit order),
                    total-traded: (+ (get total-traded market-data) quantity),
                    total-listed: (- (get total-listed market-data) quantity),
                    active-orders: (if (is-eq new-remaining u0) 
                        (- (get active-orders market-data) u1)
                        (get active-orders market-data))
                })
            )
        )
        
        (var-set trade-id-nonce new-trade-id)
        (var-set total-volume-traded (+ (var-get total-volume-traded) quantity))
        (ok new-trade-id)
    )
)

;; Credit Retirement Functions
(define-public (retire-credits 
    (project-id uint)
    (amount uint)
    (reason (string-ascii 200))
    (certificate (string-ascii 100)))
    (let
        (
            (user-balance (default-to u0 
                (get balance (map-get? user-balances 
                    { owner: tx-sender, project-id: project-id }))))
            (new-retirement-id (+ (var-get retirement-id-nonce) u1))
        )
        (asserts! (>= user-balance amount) err-insufficient-balance)
        (asserts! (> amount u0) err-invalid-amount)
        
        (map-set retired-credits
            { owner: tx-sender, project-id: project-id, retirement-id: new-retirement-id }
            {
                amount: amount,
                reason: reason,
                retired-at: stacks-block-height,
                retirement-certificate: certificate
            }
        )
        
        (map-set user-balances
            { owner: tx-sender, project-id: project-id }
            { balance: (- user-balance amount) }
        )
        
        (var-set retirement-id-nonce new-retirement-id)
        (ok new-retirement-id)
    )
)

;; Deposit/Withdraw Functions
(define-public (deposit-credits (project-id uint) (amount uint))
    (let
        (
            (current-balance (default-to u0 
                (get balance (map-get? user-balances 
                    { owner: tx-sender, project-id: project-id }))))
        )
        (asserts! (> amount u0) err-invalid-amount)
        
        (map-set user-balances
            { owner: tx-sender, project-id: project-id }
            { balance: (+ current-balance amount) }
        )
        
        (ok true)
    )
)

;; Read-Only Functions
(define-read-only (get-order (order-id uint))
    (map-get? orders { order-id: order-id })
)

(define-read-only (get-trade (trade-id uint))
    (map-get? trades { trade-id: trade-id })
)

(define-read-only (get-user-balance (owner principal) (project-id uint))
    (default-to u0 
        (get balance (map-get? user-balances { owner: owner, project-id: project-id })))
)

(define-read-only (get-retirement (owner principal) (project-id uint) (retirement-id uint))
    (map-get? retired-credits { owner: owner, project-id: project-id, retirement-id: retirement-id })
)

(define-read-only (get-market-data (project-id uint))
    (map-get? project-market-data { project-id: project-id })
)

(define-read-only (get-total-volume)
    (var-get total-volume-traded)
)

(define-read-only (get-platform-fee)
    (var-get platform-fee-percentage)
)

(define-read-only (get-order-count)
    (var-get order-id-nonce)
)

(define-read-only (get-trade-count)
    (var-get trade-id-nonce)
)

