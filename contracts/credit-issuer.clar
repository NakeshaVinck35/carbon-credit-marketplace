;; Credit Issuer Contract
;; Manages the issuance and lifecycle of carbon credits for verified environmental projects

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-project-exists (err u102))
(define-constant err-project-not-found (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-credit-not-found (err u105))
(define-constant err-already-verified (err u106))
(define-constant err-not-verified (err u107))
(define-constant err-insufficient-balance (err u108))

;; Data Variables
(define-data-var credit-id-nonce uint u0)
(define-data-var project-id-nonce uint u0)

;; Data Maps
(define-map projects
    { project-id: uint }
    {
        owner: principal,
        name: (string-ascii 100),
        location: (string-ascii 100),
        project-type: (string-ascii 50),
        verification-standard: (string-ascii 20),
        verified: bool,
        total-credits-issued: uint,
        impact-metric: uint,
        audit-count: uint,
        created-at: uint
    }
)

(define-map credits
    { credit-id: uint }
    {
        project-id: uint,
        owner: principal,
        amount: uint,
        vintage-year: uint,
        issued-at: uint,
        retired: bool
    }
)

(define-map project-audits
    { project-id: uint, audit-index: uint }
    {
        auditor: principal,
        audit-date: uint,
        result: (string-ascii 20),
        notes: (string-ascii 200)
    }
)

(define-map credit-balances
    { owner: principal, project-id: uint }
    { balance: uint }
)

(define-map verifiers
    { verifier: principal }
    { authorized: bool }
)

;; Authorization Functions
(define-public (add-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set verifiers { verifier: verifier } { authorized: true }))
    )
)

(define-public (remove-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set verifiers { verifier: verifier } { authorized: false }))
    )
)

(define-read-only (is-verifier (verifier principal))
    (default-to false (get authorized (map-get? verifiers { verifier: verifier })))
)

;; Project Management Functions
(define-public (register-project 
    (name (string-ascii 100))
    (location (string-ascii 100))
    (project-type (string-ascii 50))
    (verification-standard (string-ascii 20))
    (impact-metric uint))
    (let
        (
            (new-project-id (+ (var-get project-id-nonce) u1))
        )
        (asserts! (> impact-metric u0) err-invalid-amount)
        (map-set projects
            { project-id: new-project-id }
            {
                owner: tx-sender,
                name: name,
                location: location,
                project-type: project-type,
                verification-standard: verification-standard,
                verified: false,
                total-credits-issued: u0,
                impact-metric: impact-metric,
                audit-count: u0,
                created-at: stacks-block-height
            }
        )
        (var-set project-id-nonce new-project-id)
        (ok new-project-id)
    )
)

(define-public (verify-project (project-id uint))
    (let
        (
            (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
        )
        (asserts! (is-verifier tx-sender) err-not-authorized)
        (asserts! (not (get verified project)) err-already-verified)
        (ok (map-set projects
            { project-id: project-id }
            (merge project { verified: true })
        ))
    )
)

(define-public (add-audit 
    (project-id uint)
    (result (string-ascii 20))
    (notes (string-ascii 200)))
    (let
        (
            (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
            (audit-index (get audit-count project))
        )
        (asserts! (is-verifier tx-sender) err-not-authorized)
        (map-set project-audits
            { project-id: project-id, audit-index: audit-index }
            {
                auditor: tx-sender,
                audit-date: stacks-block-height,
                result: result,
                notes: notes
            }
        )
        (ok (map-set projects
            { project-id: project-id }
            (merge project { audit-count: (+ audit-index u1) })
        ))
    )
)

;; Credit Issuance Functions
(define-public (issue-credits 
    (project-id uint)
    (amount uint)
    (vintage-year uint))
    (let
        (
            (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
            (new-credit-id (+ (var-get credit-id-nonce) u1))
            (current-balance (default-to u0 
                (get balance (map-get? credit-balances 
                    { owner: tx-sender, project-id: project-id }))))
        )
        (asserts! (is-eq tx-sender (get owner project)) err-not-authorized)
        (asserts! (get verified project) err-not-verified)
        (asserts! (> amount u0) err-invalid-amount)
        
        (map-set credits
            { credit-id: new-credit-id }
            {
                project-id: project-id,
                owner: tx-sender,
                amount: amount,
                vintage-year: vintage-year,
                issued-at: stacks-block-height,
                retired: false
            }
        )
        
        (map-set credit-balances
            { owner: tx-sender, project-id: project-id }
            { balance: (+ current-balance amount) }
        )
        
        (map-set projects
            { project-id: project-id }
            (merge project { 
                total-credits-issued: (+ (get total-credits-issued project) amount)
            })
        )
        
        (var-set credit-id-nonce new-credit-id)
        (ok new-credit-id)
    )
)

;; Credit Transfer Functions
(define-public (transfer-credits 
    (project-id uint)
    (amount uint)
    (recipient principal))
    (let
        (
            (sender-balance (default-to u0 
                (get balance (map-get? credit-balances 
                    { owner: tx-sender, project-id: project-id }))))
            (recipient-balance (default-to u0 
                (get balance (map-get? credit-balances 
                    { owner: recipient, project-id: project-id }))))
        )
        (asserts! (>= sender-balance amount) err-insufficient-balance)
        (asserts! (> amount u0) err-invalid-amount)
        
        (map-set credit-balances
            { owner: tx-sender, project-id: project-id }
            { balance: (- sender-balance amount) }
        )
        
        (map-set credit-balances
            { owner: recipient, project-id: project-id }
            { balance: (+ recipient-balance amount) }
        )
        
        (ok true)
    )
)

;; Read-Only Functions
(define-read-only (get-project (project-id uint))
    (map-get? projects { project-id: project-id })
)

(define-read-only (get-credit (credit-id uint))
    (map-get? credits { credit-id: credit-id })
)

(define-read-only (get-credit-balance (owner principal) (project-id uint))
    (default-to u0 
        (get balance (map-get? credit-balances { owner: owner, project-id: project-id })))
)

(define-read-only (get-audit (project-id uint) (audit-index uint))
    (map-get? project-audits { project-id: project-id, audit-index: audit-index })
)

(define-read-only (get-project-count)
    (var-get project-id-nonce)
)

(define-read-only (get-credit-count)
    (var-get credit-id-nonce)
)

