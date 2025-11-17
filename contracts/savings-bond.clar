;; Decentralized Savings Bond Platform
;; A smart contract enabling governments to issue tokenized bonds for small investors

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_BOND_PAUSED (err u103))
(define-constant ERR_INSUFFICIENT_SUPPLY (err u104))
(define-constant ERR_NOT_MATURE (err u105))
(define-constant ERR_NO_POSITION (err u106))
(define-constant ERR_INVALID_PARAMS (err u107))
(define-constant ERR_ALREADY_REDEEMED (err u108))
(define-constant ERR_PURCHASE_LIMIT (err u109))
(define-constant ERR_BOND_EXISTS (err u110))

;; Data Variables
(define-data-var bond-series-counter uint u0)
(define-data-var platform-fee-rate uint u100) ;; 1% in basis points
(define-data-var total-fees-collected uint u0)

;; Data Maps

;; Issuer registry - authorized government entities
(define-map issuers
  principal
  {
    name: (string-ascii 100),
    registered-at: uint,
    active: bool,
    total-bonds-issued: uint
  }
)

;; Bond series details
(define-map bond-series
  uint ;; bond-id
  {
    issuer: principal,
    name: (string-ascii 50),
    face-value: uint,
    interest-rate: uint, ;; annual rate in basis points (e.g., 500 = 5%)
    maturity-period: uint, ;; blocks until maturity
    max-supply: uint,
    total-issued: uint,
    min-purchase: uint,
    max-purchase: uint,
    created-at: uint,
    paused: bool,
    redemption-enabled: bool
  }
)

;; Investor positions - tracks individual bond holdings
(define-map investor-positions
  { bond-id: uint, investor: principal }
  {
    quantity: uint,
    purchase-date: uint,
    total-paid: uint,
    redeemed: bool,
    redemption-date: uint
  }
)

;; Investor bond list - tracks which bonds an investor holds
(define-map investor-bond-list
  principal
  (list 100 uint)
)

;; Bond series financial tracking
(define-map bond-financials
  uint
  {
    total-principal-issued: uint,
    total-principal-redeemed: uint,
    total-interest-paid: uint,
    active-investors: uint
  }
)

;; Private Functions

;; Calculate interest accrued on a bond position
(define-private (calculate-interest 
  (principal-amount uint)
  (interest-rate uint)
  (blocks-held uint)
  (maturity-period uint))
  (let
    (
      (rate-decimal (/ interest-rate u10000)) ;; convert basis points
      (time-factor (/ blocks-held maturity-period))
      (interest (/ (* (* principal-amount interest-rate) blocks-held) (* u10000 maturity-period)))
    )
    interest
  )
)

;; Check if caller is authorized issuer
(define-private (is-authorized-issuer (issuer principal))
  (match (map-get? issuers issuer)
    issuer-data (get active issuer-data)
    false
  )
)

;; Add bond to investor's list
(define-private (add-bond-to-investor-list (investor principal) (bond-id uint))
  (let
    (
      (current-list (default-to (list) (map-get? investor-bond-list investor)))
    )
    (map-set investor-bond-list investor (unwrap-panic (as-max-len? (append current-list bond-id) u100)))
  )
)

;; Public Functions - Issuer Management

;; Register a new government issuer
(define-public (register-issuer (issuer principal) (name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? issuers issuer)) ERR_BOND_EXISTS)
    (ok (map-set issuers issuer
      {
        name: name,
        registered-at: stacks-block-height,
        active: true,
        total-bonds-issued: u0
      }
    ))
  )
)

;; Deactivate an issuer
(define-public (deactivate-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (match (map-get? issuers issuer)
      issuer-data
        (ok (map-set issuers issuer (merge issuer-data { active: false })))
      ERR_NOT_FOUND
    )
  )
)

;; Public Functions - Bond Series Management

;; Create a new bond series
(define-public (create-bond-series
  (name (string-ascii 50))
  (face-value uint)
  (interest-rate uint)
  (maturity-period uint)
  (max-supply uint)
  (min-purchase uint)
  (max-purchase uint))
  (let
    (
      (bond-id (+ (var-get bond-series-counter) u1))
      (issuer tx-sender)
    )
    (asserts! (is-authorized-issuer issuer) ERR_UNAUTHORIZED)
    (asserts! (> face-value u0) ERR_INVALID_PARAMS)
    (asserts! (> interest-rate u0) ERR_INVALID_PARAMS)
    (asserts! (> maturity-period u0) ERR_INVALID_PARAMS)
    (asserts! (> max-supply u0) ERR_INVALID_PARAMS)
    (asserts! (and (> min-purchase u0) (<= min-purchase max-purchase)) ERR_INVALID_PARAMS)
    
    (map-set bond-series bond-id
      {
        issuer: issuer,
        name: name,
        face-value: face-value,
        interest-rate: interest-rate,
        maturity-period: maturity-period,
        max-supply: max-supply,
        total-issued: u0,
        min-purchase: min-purchase,
        max-purchase: max-purchase,
        created-at: stacks-block-height,
        paused: false,
        redemption-enabled: true
      }
    )
    
    (map-set bond-financials bond-id
      {
        total-principal-issued: u0,
        total-principal-redeemed: u0,
        total-interest-paid: u0,
        active-investors: u0
      }
    )
    
    (var-set bond-series-counter bond-id)
    
    ;; Update issuer stats
    (match (map-get? issuers issuer)
      issuer-data
        (map-set issuers issuer 
          (merge issuer-data { total-bonds-issued: (+ (get total-bonds-issued issuer-data) u1) }))
      false
    )
    
    (ok bond-id)
  )
)

;; Pause bond series sales
(define-public (pause-bond-series (bond-id uint))
  (let
    (
      (bond-data (unwrap! (map-get? bond-series bond-id) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get issuer bond-data)) ERR_UNAUTHORIZED)
    (ok (map-set bond-series bond-id (merge bond-data { paused: true })))
  )
)

;; Unpause bond series sales
(define-public (unpause-bond-series (bond-id uint))
  (let
    (
      (bond-data (unwrap! (map-get? bond-series bond-id) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get issuer bond-data)) ERR_UNAUTHORIZED)
    (ok (map-set bond-series bond-id (merge bond-data { paused: false })))
  )
)

;; Toggle redemption status
(define-public (toggle-redemption (bond-id uint) (enabled bool))
  (let
    (
      (bond-data (unwrap! (map-get? bond-series bond-id) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get issuer bond-data)) ERR_UNAUTHORIZED)
    (ok (map-set bond-series bond-id (merge bond-data { redemption-enabled: enabled })))
  )
)

;; Public Functions - Investor Operations

;; Purchase bonds
(define-public (purchase-bond (bond-id uint) (quantity uint))
  (let
    (
      (bond-data (unwrap! (map-get? bond-series bond-id) ERR_NOT_FOUND))
      (investor tx-sender)
      (total-cost (* quantity (get face-value bond-data)))
      (new-total-issued (+ (get total-issued bond-data) quantity))
      (existing-position (map-get? investor-positions { bond-id: bond-id, investor: investor }))
    )
    ;; Validation checks
    (asserts! (not (get paused bond-data)) ERR_BOND_PAUSED)
    (asserts! (>= quantity (get min-purchase bond-data)) ERR_PURCHASE_LIMIT)
    (asserts! (<= quantity (get max-purchase bond-data)) ERR_PURCHASE_LIMIT)
    (asserts! (<= new-total-issued (get max-supply bond-data)) ERR_INSUFFICIENT_SUPPLY)
    (asserts! (> quantity u0) ERR_INVALID_AMOUNT)
    
    ;; Transfer payment from investor to contract
    (try! (stx-transfer? total-cost investor (as-contract tx-sender)))
    
    ;; Update or create investor position
    (match existing-position
      position
        ;; Update existing position
        (map-set investor-positions { bond-id: bond-id, investor: investor }
          {
            quantity: (+ (get quantity position) quantity),
            purchase-date: (get purchase-date position),
            total-paid: (+ (get total-paid position) total-cost),
            redeemed: false,
            redemption-date: u0
          }
        )
      ;; Create new position
      (begin
        (map-set investor-positions { bond-id: bond-id, investor: investor }
          {
            quantity: quantity,
            purchase-date: stacks-block-height,
            total-paid: total-cost,
            redeemed: false,
            redemption-date: u0
          }
        )
        (add-bond-to-investor-list investor bond-id)
        ;; Increment active investors
        (match (map-get? bond-financials bond-id)
          financials
            (map-set bond-financials bond-id
              (merge financials { active-investors: (+ (get active-investors financials) u1) }))
          false
        )
      )
    )
    
    ;; Update bond series
    (map-set bond-series bond-id (merge bond-data { total-issued: new-total-issued }))
    
    ;; Update financials
    (match (map-get? bond-financials bond-id)
      financials
        (map-set bond-financials bond-id
          (merge financials { total-principal-issued: (+ (get total-principal-issued financials) total-cost) }))
      false
    )
    
    (ok { bond-id: bond-id, quantity: quantity, total-cost: total-cost })
  )
)

;; Redeem bonds at maturity
(define-public (redeem-bond (bond-id uint))
  (let
    (
      (bond-data (unwrap! (map-get? bond-series bond-id) ERR_NOT_FOUND))
      (investor tx-sender)
      (position (unwrap! (map-get? investor-positions { bond-id: bond-id, investor: investor }) ERR_NO_POSITION))
      (blocks-held (- stacks-block-height (get purchase-date position)))
      (principal-amount (get total-paid position))
      (interest (calculate-interest 
        principal-amount 
        (get interest-rate bond-data) 
        blocks-held
        (get maturity-period bond-data)))
      (total-redemption (+ principal-amount interest))
    )
    ;; Validation
    (asserts! (not (get redeemed position)) ERR_ALREADY_REDEEMED)
    (asserts! (get redemption-enabled bond-data) ERR_BOND_PAUSED)
    (asserts! (>= blocks-held (get maturity-period bond-data)) ERR_NOT_MATURE)
    
    ;; Transfer redemption amount to investor
    (try! (as-contract (stx-transfer? total-redemption tx-sender investor)))
    
    ;; Update position as redeemed
    (map-set investor-positions { bond-id: bond-id, investor: investor }
      (merge position { redeemed: true, redemption-date: stacks-block-height }))
    
    ;; Update financials
    (match (map-get? bond-financials bond-id)
      financials
        (map-set bond-financials bond-id
          (merge financials 
            { 
              total-principal-redeemed: (+ (get total-principal-redeemed financials) principal-amount),
              total-interest-paid: (+ (get total-interest-paid financials) interest)
            }))
      false
    )
    
    (ok { principal: principal-amount, interest: interest, total: total-redemption })
  )
)

;; Read-Only Functions

;; Get bond series details
(define-read-only (get-bond-details (bond-id uint))
  (map-get? bond-series bond-id)
)

;; Get investor position
(define-read-only (get-investor-position (bond-id uint) (investor principal))
  (map-get? investor-positions { bond-id: bond-id, investor: investor })
)

;; Get issuer details
(define-read-only (get-issuer-details (issuer principal))
  (map-get? issuers issuer)
)

;; Get bond financials
(define-read-only (get-bond-financials (bond-id uint))
  (map-get? bond-financials bond-id)
)

;; Calculate redemption value for a position
(define-read-only (calculate-redemption-value (bond-id uint) (investor principal))
  (match (map-get? bond-series bond-id)
    bond-data
      (match (map-get? investor-positions { bond-id: bond-id, investor: investor })
        position
          (let
            (
              (blocks-held (- stacks-block-height (get purchase-date position)))
              (principal-amount (get total-paid position))
              (interest (calculate-interest 
                principal-amount 
                (get interest-rate bond-data) 
                blocks-held
                (get maturity-period bond-data)))
            )
            (ok { principal: principal-amount, interest: interest, total: (+ principal-amount interest) })
          )
        ERR_NO_POSITION
      )
    ERR_NOT_FOUND
  )
)

;; Check if bond is mature
(define-read-only (is-bond-mature (bond-id uint) (investor principal))
  (match (map-get? bond-series bond-id)
    bond-data
      (match (map-get? investor-positions { bond-id: bond-id, investor: investor })
        position
          (ok (>= (- stacks-block-height (get purchase-date position)) (get maturity-period bond-data)))
        ERR_NO_POSITION
      )
    ERR_NOT_FOUND
  )
)

;; Get total bonds issued vs max supply
(define-read-only (get-total-issued (bond-id uint))
  (match (map-get? bond-series bond-id)
    bond-data
      (ok { 
        total-issued: (get total-issued bond-data), 
        max-supply: (get max-supply bond-data),
        available: (- (get max-supply bond-data) (get total-issued bond-data))
      })
    ERR_NOT_FOUND
  )
)

;; Get investor's bond list
(define-read-only (get-investor-bonds (investor principal))
  (map-get? investor-bond-list investor)
)

;; Get current bond series counter
(define-read-only (get-bond-series-counter)
  (ok (var-get bond-series-counter))
)

;; Get platform fee rate
(define-read-only (get-platform-fee-rate)
  (ok (var-get platform-fee-rate))
)

;; Get total fees collected
(define-read-only (get-total-fees-collected)
  (ok (var-get total-fees-collected))
)

;; Check if address is authorized issuer
(define-read-only (check-issuer-status (issuer principal))
  (ok (is-authorized-issuer issuer))
)

;; title: savings-bond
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

