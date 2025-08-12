(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_BALANCE (err u101))
(define-constant ERR_INSUFFICIENT_MARGIN (err u102))
(define-constant ERR_POSITION_NOT_FOUND (err u103))
(define-constant ERR_INVALID_LEVERAGE (err u104))
(define-constant ERR_POSITION_UNDERWATER (err u105))
(define-constant ERR_LIQUIDATION_THRESHOLD (err u106))
(define-constant ERR_INVALID_AMOUNT (err u107))
(define-constant ERR_MARKET_CLOSED (err u108))
(define-constant ERR_INSUFFICIENT_LIQUIDITY (err u109))
(define-constant ERR_ORDER_NOT_FOUND (err u110))
(define-constant ERR_INVALID_PRICE_TARGET (err u111))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MAX_LEVERAGE u10)
(define-constant LIQUIDATION_THRESHOLD u8000)
(define-constant MAINTENANCE_MARGIN u1000)
(define-constant PRECISION u10000)

(define-map user-balances principal uint)
(define-map positions 
  {user: principal, id: uint} 
  {
    asset: (string-ascii 10),
    size: uint,
    entry-price: uint,
    leverage: uint,
    margin: uint,
    is-long: bool,
    timestamp: uint
  })

(define-map position-counter principal uint)
(define-map asset-prices (string-ascii 10) uint)
(define-map total-liquidity principal uint)
(define-map market-status (string-ascii 10) bool)
(define-map stop-loss-orders 
  {user: principal, id: uint} 
  {price-target: uint, is-active: bool})
(define-map take-profit-orders 
  {user: principal, id: uint} 
  {price-target: uint, is-active: bool})

(define-data-var platform-fee uint u50)
(define-data-var total-positions uint u0)

(define-public (deposit (amount uint))
  (let ((current-balance (default-to u0 (map-get? user-balances tx-sender))))
    (if (> amount u0)
      (begin
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (map-set user-balances tx-sender (+ current-balance amount))
        (ok amount))
      ERR_INVALID_AMOUNT)))

(define-public (withdraw (amount uint))
  (let ((current-balance (default-to u0 (map-get? user-balances tx-sender))))
    (if (and (> amount u0) (>= current-balance amount))
      (begin
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        (map-set user-balances tx-sender (- current-balance amount))
        (ok amount))
      ERR_INSUFFICIENT_BALANCE)))

(define-public (open-position (asset (string-ascii 10)) (size uint) (leverage uint) (is-long bool))
  (let (
    (user-balance (default-to u0 (map-get? user-balances tx-sender)))
    (required-margin (/ size leverage))
    (asset-price (default-to u0 (map-get? asset-prices asset)))
    (position-id (+ (default-to u0 (map-get? position-counter tx-sender)) u1))
    (market-open (default-to false (map-get? market-status asset)))
    (fee (/ (* size (var-get platform-fee)) PRECISION))
    (total-cost (+ required-margin fee))
  )
    (asserts! market-open ERR_MARKET_CLOSED)
    (asserts! (and (> size u0) (> leverage u0) (<= leverage MAX_LEVERAGE)) ERR_INVALID_LEVERAGE)
    (asserts! (> asset-price u0) ERR_INVALID_AMOUNT)
    (asserts! (>= user-balance total-cost) ERR_INSUFFICIENT_BALANCE)
    
    (map-set user-balances tx-sender (- user-balance total-cost))
    (map-set positions 
      {user: tx-sender, id: position-id}
      {
        asset: asset,
        size: size,
        entry-price: asset-price,
        leverage: leverage,
        margin: required-margin,
        is-long: is-long,
        timestamp: stacks-block-height
      })
    (map-set position-counter tx-sender position-id)
    (var-set total-positions (+ (var-get total-positions) u1))
    (ok position-id)))

(define-public (close-position (position-id uint))
  (let (
    (position-key {user: tx-sender, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (current-price (default-to u0 (map-get? asset-prices (get asset position-data))))
    (entry-price (get entry-price position-data))
    (size (get size position-data))
    (leverage (get leverage position-data))
    (margin (get margin position-data))
    (is-long (get is-long position-data))
    (price-change (if is-long (- current-price entry-price) (- entry-price current-price)))
    (pnl (/ (* size price-change leverage) PRECISION))
    (final-amount (+ margin pnl))
    (user-balance (default-to u0 (map-get? user-balances tx-sender)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (map-delete positions position-key)
    (map-delete stop-loss-orders position-key)
    (map-delete take-profit-orders position-key)
    (map-set user-balances tx-sender (+ user-balance final-amount))
    (var-set total-positions (- (var-get total-positions) u1))
    (ok final-amount)))

(define-public (liquidate-position (user principal) (position-id uint))
  (let (
    (position-key {user: user, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (current-price (default-to u0 (map-get? asset-prices (get asset position-data))))
    (entry-price (get entry-price position-data))
    (size (get size position-data))
    (leverage (get leverage position-data))
    (margin (get margin position-data))
    (is-long (get is-long position-data))
    (price-change (if is-long (- current-price entry-price) (- entry-price current-price)))
    (pnl (/ (* size price-change leverage) PRECISION))
    (margin-ratio (/ (* (+ margin pnl) PRECISION) margin))
    (liquidation-reward (/ margin u20))
    (remaining-margin (- margin liquidation-reward))
    (user-balance (default-to u0 (map-get? user-balances user)))
    (liquidator-balance (default-to u0 (map-get? user-balances tx-sender)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (asserts! (< margin-ratio LIQUIDATION_THRESHOLD) ERR_LIQUIDATION_THRESHOLD)
    
    (map-delete positions position-key)
    (map-delete stop-loss-orders position-key)
    (map-delete take-profit-orders position-key)
    (map-set user-balances user (+ user-balance remaining-margin))
    (map-set user-balances tx-sender (+ liquidator-balance liquidation-reward))
    (var-set total-positions (- (var-get total-positions) u1))
    (ok liquidation-reward)))

(define-public (add-margin (position-id uint) (amount uint))
  (let (
    (position-key {user: tx-sender, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (user-balance (default-to u0 (map-get? user-balances tx-sender)))
    (current-margin (get margin position-data))
  )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= user-balance amount) ERR_INSUFFICIENT_BALANCE)
    
    (map-set user-balances tx-sender (- user-balance amount))
    (map-set positions position-key (merge position-data {margin: (+ current-margin amount)}))
    (ok (+ current-margin amount))))

(define-public (set-stop-loss (position-id uint) (price-target uint))
  (let (
    (position-key {user: tx-sender, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (entry-price (get entry-price position-data))
    (is-long (get is-long position-data))
  )
    (asserts! (> price-target u0) ERR_INVALID_AMOUNT)
    (asserts! 
      (if is-long 
        (< price-target entry-price) 
        (> price-target entry-price)) 
      ERR_INVALID_PRICE_TARGET)
    (map-set stop-loss-orders position-key {price-target: price-target, is-active: true})
    (ok price-target)))

(define-public (set-take-profit (position-id uint) (price-target uint))
  (let (
    (position-key {user: tx-sender, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (entry-price (get entry-price position-data))
    (is-long (get is-long position-data))
  )
    (asserts! (> price-target u0) ERR_INVALID_AMOUNT)
    (asserts! 
      (if is-long 
        (> price-target entry-price) 
        (< price-target entry-price)) 
      ERR_INVALID_PRICE_TARGET)
    (map-set take-profit-orders position-key {price-target: price-target, is-active: true})
    (ok price-target)))

(define-public (cancel-stop-loss (position-id uint))
  (let ((position-key {user: tx-sender, id: position-id}))
    (asserts! (is-some (map-get? positions position-key)) ERR_POSITION_NOT_FOUND)
    (map-delete stop-loss-orders position-key)
    (ok true)))

(define-public (cancel-take-profit (position-id uint))
  (let ((position-key {user: tx-sender, id: position-id}))
    (asserts! (is-some (map-get? positions position-key)) ERR_POSITION_NOT_FOUND)
    (map-delete take-profit-orders position-key)
    (ok true)))

(define-public (execute-stop-loss-order (user principal) (position-id uint))
  (let (
    (position-key {user: user, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (stop-loss-order (unwrap! (map-get? stop-loss-orders position-key) ERR_ORDER_NOT_FOUND))
    (current-price (default-to u0 (map-get? asset-prices (get asset position-data))))
    (price-target (get price-target stop-loss-order))
    (is-long (get is-long position-data))
    (entry-price (get entry-price position-data))
    (size (get size position-data))
    (leverage (get leverage position-data))
    (margin (get margin position-data))
    (price-change (if is-long (- current-price entry-price) (- entry-price current-price)))
    (pnl (/ (* size price-change leverage) PRECISION))
    (final-amount (+ margin pnl))
    (user-balance (default-to u0 (map-get? user-balances user)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (asserts! (get is-active stop-loss-order) ERR_ORDER_NOT_FOUND)
    (asserts! 
      (if is-long 
        (<= current-price price-target) 
        (>= current-price price-target)) 
      ERR_INVALID_PRICE_TARGET)
    
    (map-delete positions position-key)
    (map-delete stop-loss-orders position-key)
    (map-delete take-profit-orders position-key)
    (map-set user-balances user (+ user-balance final-amount))
    (var-set total-positions (- (var-get total-positions) u1))
    (ok final-amount)))

(define-public (execute-take-profit-order (user principal) (position-id uint))
  (let (
    (position-key {user: user, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (take-profit-order (unwrap! (map-get? take-profit-orders position-key) ERR_ORDER_NOT_FOUND))
    (current-price (default-to u0 (map-get? asset-prices (get asset position-data))))
    (price-target (get price-target take-profit-order))
    (is-long (get is-long position-data))
    (entry-price (get entry-price position-data))
    (size (get size position-data))
    (leverage (get leverage position-data))
    (margin (get margin position-data))
    (price-change (if is-long (- current-price entry-price) (- entry-price current-price)))
    (pnl (/ (* size price-change leverage) PRECISION))
    (final-amount (+ margin pnl))
    (user-balance (default-to u0 (map-get? user-balances user)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (asserts! (get is-active take-profit-order) ERR_ORDER_NOT_FOUND)
    (asserts! 
      (if is-long 
        (>= current-price price-target) 
        (<= current-price price-target)) 
      ERR_INVALID_PRICE_TARGET)
    
    (map-delete positions position-key)
    (map-delete stop-loss-orders position-key)
    (map-delete take-profit-orders position-key)
    (map-set user-balances user (+ user-balance final-amount))
    (var-set total-positions (- (var-get total-positions) u1))
    (ok final-amount)))

(define-public (set-asset-price (asset (string-ascii 10)) (price uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> price u0) ERR_INVALID_AMOUNT)
    (map-set asset-prices asset price)
    (ok price)))

(define-public (set-market-status (asset (string-ascii 10)) (status bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set market-status asset status)
    (ok status)))

(define-public (set-platform-fee (fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= fee u500) ERR_INVALID_AMOUNT)
    (var-set platform-fee fee)
    (ok fee)))

(define-read-only (get-user-balance (user principal))
  (default-to u0 (map-get? user-balances user)))

(define-read-only (get-position (user principal) (position-id uint))
  (map-get? positions {user: user, id: position-id}))

(define-read-only (get-asset-price (asset (string-ascii 10)))
  (default-to u0 (map-get? asset-prices asset)))

(define-read-only (get-position-pnl (user principal) (position-id uint))
  (let (
    (position-data (unwrap! (map-get? positions {user: user, id: position-id}) ERR_POSITION_NOT_FOUND))
    (current-price (default-to u0 (map-get? asset-prices (get asset position-data))))
    (entry-price (get entry-price position-data))
    (size (get size position-data))
    (leverage (get leverage position-data))
    (is-long (get is-long position-data))
    (price-change (if is-long (- current-price entry-price) (- entry-price current-price)))
  )
    (ok (/ (* size price-change leverage) PRECISION))))

(define-read-only (get-margin-ratio (user principal) (position-id uint))
  (let (
    (position-data (unwrap! (map-get? positions {user: user, id: position-id}) ERR_POSITION_NOT_FOUND))
    (current-price (default-to u0 (map-get? asset-prices (get asset position-data))))
    (entry-price (get entry-price position-data))
    (size (get size position-data))
    (leverage (get leverage position-data))
    (margin (get margin position-data))
    (is-long (get is-long position-data))
    (price-change (if is-long (- current-price entry-price) (- entry-price current-price)))
    (pnl (/ (* size price-change leverage) PRECISION))
  )
    (ok (/ (* (+ margin pnl) PRECISION) margin))))

(define-read-only (is-liquidatable (user principal) (position-id uint))
  (let (
    (margin-ratio-result (get-margin-ratio user position-id))
  )
    (match margin-ratio-result
      ratio (ok (< ratio LIQUIDATION_THRESHOLD))
      err-val (err err-val))))

(define-read-only (get-platform-fee)
  (var-get platform-fee))

(define-read-only (get-total-positions)
  (var-get total-positions))

(define-read-only (get-market-status (asset (string-ascii 10)))
  (default-to false (map-get? market-status asset)))

(define-read-only (get-stop-loss-order (user principal) (position-id uint))
  (map-get? stop-loss-orders {user: user, id: position-id}))

(define-read-only (get-take-profit-order (user principal) (position-id uint))
  (map-get? take-profit-orders {user: user, id: position-id}))

(define-read-only (has-active-orders (user principal) (position-id uint))
  (let (
    (position-key {user: user, id: position-id})
    (stop-loss (map-get? stop-loss-orders position-key))
    (take-profit (map-get? take-profit-orders position-key))
  )
    (ok {
      stop-loss: (is-some stop-loss),
      take-profit: (is-some take-profit)
    })))

(define-read-only (check-order-triggers (user principal) (position-id uint))
  (let (
    (position-key {user: user, id: position-id})
    (position-data (unwrap! (map-get? positions position-key) ERR_POSITION_NOT_FOUND))
    (current-price (default-to u0 (map-get? asset-prices (get asset position-data))))
    (is-long (get is-long position-data))
    (stop-loss-order (map-get? stop-loss-orders position-key))
    (take-profit-order (map-get? take-profit-orders position-key))
  )
    (ok {
      stop-loss-triggered: (match stop-loss-order
        order (if is-long 
                (<= current-price (get price-target order))
                (>= current-price (get price-target order)))
        false),
      take-profit-triggered: (match take-profit-order
        order (if is-long 
                (>= current-price (get price-target order))
                (<= current-price (get price-target order)))
        false)
    })))

(begin
  (map-set asset-prices "BTC" u50000)
  (map-set asset-prices "ETH" u3000)
  (map-set asset-prices "SOL" u100)
  (map-set market-status "BTC" true)
  (map-set market-status "ETH" true)
  (map-set market-status "SOL" true)
)
