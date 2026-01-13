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
(define-constant ERR_NO_TRADING_HISTORY (err u112))
(define-constant ERR_ALREADY_REFERRED (err u113))
(define-constant ERR_SELF_REFERRAL (err u114))
(define-constant ERR_INVALID_REFERRER (err u115))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MAX_LEVERAGE u10)
(define-constant LIQUIDATION_THRESHOLD u8000)
(define-constant MAINTENANCE_MARGIN u1000)
(define-constant PRECISION u10000)
(define-constant REFERRAL_REWARD_RATE u2000)
(define-constant REFEREE_DISCOUNT_RATE u500)
(define-constant TIER_2_THRESHOLD u5)
(define-constant TIER_3_THRESHOLD u20)
(define-constant TIER_2_BONUS u500)
(define-constant TIER_3_BONUS u1000)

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
(define-map position-history 
  {user: principal, trade-id: uint} 
  {
    asset: (string-ascii 10),
    size: uint,
    entry-price: uint,
    exit-price: uint,
    leverage: uint,
    pnl: int,
    is-long: bool,
    is-profitable: bool,
    open-timestamp: uint,
    close-timestamp: uint,
    duration: uint,
    close-type: (string-ascii 20)
  })
(define-map user-stats 
  principal 
  {
    total-trades: uint,
    winning-trades: uint,
    losing-trades: uint,
    total-pnl: int,
    total-volume: uint,
    largest-win: uint,
    largest-loss: uint,
    avg-trade-duration: uint,
    last-trade-id: uint
  })
(define-map referral-relationships 
  principal 
  {
    referrer: principal,
    has-referrer: bool,
    join-timestamp: uint
  })
(define-map referrer-stats 
  principal 
  {
    total-referrals: uint,
    active-referrals: uint,
    total-rewards-earned: uint,
    total-volume-generated: uint,
    tier: uint
  })
(define-map unclaimed-rewards principal uint)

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
    (base-fee (/ (* size (var-get platform-fee)) PRECISION))
    (referral-info (map-get? referral-relationships tx-sender))
    (has-referrer (match referral-info relationship (get has-referrer relationship) false))
    (discount (if has-referrer (/ (* base-fee REFEREE_DISCOUNT_RATE) PRECISION) u0))
    (fee (- base-fee discount))
    (total-cost (+ required-margin fee))
  )
    (asserts! market-open ERR_MARKET_CLOSED)
    (asserts! (and (> size u0) (> leverage u0) (<= leverage MAX_LEVERAGE)) ERR_INVALID_LEVERAGE)
    (asserts! (> asset-price u0) ERR_INVALID_AMOUNT)
    (asserts! (>= user-balance total-cost) ERR_INSUFFICIENT_BALANCE)
    
    (if has-referrer
      (unwrap-panic (process-referral-rewards tx-sender base-fee size))
      true)
    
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
    (pnl-raw (/ (* size price-change leverage) PRECISION))
    (pnl (to-int pnl-raw))
    (final-amount (+ margin pnl-raw))
    (user-balance (default-to u0 (map-get? user-balances tx-sender)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (unwrap-panic (record-trade-history tx-sender position-data current-price pnl "manual-close"))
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
    (pnl-raw (/ (* size price-change leverage) PRECISION))
    (pnl (to-int pnl-raw))
    (margin-ratio (/ (* (+ margin pnl-raw) PRECISION) margin))
    (liquidation-reward (/ margin u20))
    (remaining-margin (- margin liquidation-reward))
    (user-balance (default-to u0 (map-get? user-balances user)))
    (liquidator-balance (default-to u0 (map-get? user-balances tx-sender)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (asserts! (< margin-ratio LIQUIDATION_THRESHOLD) ERR_LIQUIDATION_THRESHOLD)
    
    (unwrap-panic (record-trade-history user position-data current-price pnl "liquidation"))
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
    (pnl-raw (/ (* size price-change leverage) PRECISION))
    (pnl (to-int pnl-raw))
    (final-amount (+ margin pnl-raw))
    (user-balance (default-to u0 (map-get? user-balances user)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (asserts! (get is-active stop-loss-order) ERR_ORDER_NOT_FOUND)
    (asserts! 
      (if is-long 
        (<= current-price price-target) 
        (>= current-price price-target)) 
      ERR_INVALID_PRICE_TARGET)
    
    (unwrap-panic (record-trade-history user position-data current-price pnl "stop-loss"))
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
    (pnl-raw (/ (* size price-change leverage) PRECISION))
    (pnl (to-int pnl-raw))
    (final-amount (+ margin pnl-raw))
    (user-balance (default-to u0 (map-get? user-balances user)))
  )
    (asserts! (> current-price u0) ERR_INVALID_AMOUNT)
    (asserts! (get is-active take-profit-order) ERR_ORDER_NOT_FOUND)
    (asserts! 
      (if is-long 
        (>= current-price price-target) 
        (<= current-price price-target)) 
      ERR_INVALID_PRICE_TARGET)
    
    (unwrap-panic (record-trade-history user position-data current-price pnl "take-profit"))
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

(define-public (register-referral (referrer principal))
  (let (
    (current-relationship (map-get? referral-relationships tx-sender))
    (referrer-exists (is-some (map-get? user-balances referrer)))
  )
    (asserts! (is-none current-relationship) ERR_ALREADY_REFERRED)
    (asserts! (not (is-eq tx-sender referrer)) ERR_SELF_REFERRAL)
    (asserts! referrer-exists ERR_INVALID_REFERRER)
    
    (map-set referral-relationships tx-sender {
      referrer: referrer,
      has-referrer: true,
      join-timestamp: stacks-block-height
    })
    
    (let (
      (referrer-data (default-to {total-referrals: u0, active-referrals: u0, total-rewards-earned: u0, total-volume-generated: u0, tier: u1} (map-get? referrer-stats referrer)))
      (new-total (+ (get total-referrals referrer-data) u1))
      (new-active (+ (get active-referrals referrer-data) u1))
      (new-tier (if (>= new-total TIER_3_THRESHOLD) u3 (if (>= new-total TIER_2_THRESHOLD) u2 u1)))
    )
      (map-set referrer-stats referrer {
        total-referrals: new-total,
        active-referrals: new-active,
        total-rewards-earned: (get total-rewards-earned referrer-data),
        total-volume-generated: (get total-volume-generated referrer-data),
        tier: new-tier
      }))
    (ok true)))

(define-public (claim-referral-rewards)
  (let (
    (unclaimed (default-to u0 (map-get? unclaimed-rewards tx-sender)))
    (user-balance (default-to u0 (map-get? user-balances tx-sender)))
  )
    (asserts! (> unclaimed u0) ERR_INVALID_AMOUNT)
    (map-set unclaimed-rewards tx-sender u0)
    (map-set user-balances tx-sender (+ user-balance unclaimed))
    (ok unclaimed)))

(define-private (process-referral-rewards (trader principal) (fee uint) (volume uint))
  (let (
    (referral-info (unwrap! (map-get? referral-relationships trader) (ok false)))
    (referrer (get referrer referral-info))
    (referrer-data (default-to {total-referrals: u0, active-referrals: u0, total-rewards-earned: u0, total-volume-generated: u0, tier: u1} (map-get? referrer-stats referrer)))
    (tier (get tier referrer-data))
    (tier-bonus (if (is-eq tier u3) TIER_3_BONUS (if (is-eq tier u2) TIER_2_BONUS u0)))
    (reward-rate (+ REFERRAL_REWARD_RATE tier-bonus))
    (reward (/ (* fee reward-rate) PRECISION))
    (current-unclaimed (default-to u0 (map-get? unclaimed-rewards referrer)))
  )
    (map-set unclaimed-rewards referrer (+ current-unclaimed reward))
    (map-set referrer-stats referrer {
      total-referrals: (get total-referrals referrer-data),
      active-referrals: (get active-referrals referrer-data),
      total-rewards-earned: (+ (get total-rewards-earned referrer-data) reward),
      total-volume-generated: (+ (get total-volume-generated referrer-data) volume),
      tier: tier
    })
    (ok true)))

(define-private (record-trade-history (user principal) (position-data {asset: (string-ascii 10), size: uint, entry-price: uint, leverage: uint, margin: uint, is-long: bool, timestamp: uint}) (exit-price uint) (pnl int) (close-type (string-ascii 20)))
  (let (
    (current-stats (default-to {total-trades: u0, winning-trades: u0, losing-trades: u0, total-pnl: 0, total-volume: u0, largest-win: u0, largest-loss: u0, avg-trade-duration: u0, last-trade-id: u0} (map-get? user-stats user)))
    (trade-id (+ (get last-trade-id current-stats) u1))
    (is-profitable (>= pnl 0))
    (duration (- stacks-block-height (get timestamp position-data)))
    (abs-pnl (if is-profitable (to-uint pnl) (to-uint (- 0 pnl))))
    (new-total-trades (+ (get total-trades current-stats) u1))
    (new-winning-trades (if is-profitable (+ (get winning-trades current-stats) u1) (get winning-trades current-stats)))
    (new-losing-trades (if is-profitable (get losing-trades current-stats) (+ (get losing-trades current-stats) u1)))
    (new-total-pnl (+ (get total-pnl current-stats) pnl))
    (new-total-volume (+ (get total-volume current-stats) (get size position-data)))
    (new-largest-win (if (and is-profitable (> abs-pnl (get largest-win current-stats))) abs-pnl (get largest-win current-stats)))
    (new-largest-loss (if (and (not is-profitable) (> abs-pnl (get largest-loss current-stats))) abs-pnl (get largest-loss current-stats)))
    (total-duration (+ (* (get avg-trade-duration current-stats) (get total-trades current-stats)) duration))
    (new-avg-duration (/ total-duration new-total-trades))
  )
    (map-set position-history 
      {user: user, trade-id: trade-id}
      {
        asset: (get asset position-data),
        size: (get size position-data),
        entry-price: (get entry-price position-data),
        exit-price: exit-price,
        leverage: (get leverage position-data),
        pnl: pnl,
        is-long: (get is-long position-data),
        is-profitable: is-profitable,
        open-timestamp: (get timestamp position-data),
        close-timestamp: stacks-block-height,
        duration: duration,
        close-type: close-type
      })
    (map-set user-stats user {
      total-trades: new-total-trades,
      winning-trades: new-winning-trades,
      losing-trades: new-losing-trades,
      total-pnl: new-total-pnl,
      total-volume: new-total-volume,
      largest-win: new-largest-win,
      largest-loss: new-largest-loss,
      avg-trade-duration: new-avg-duration,
      last-trade-id: trade-id
    })
    (ok trade-id)))

(define-read-only (get-user-balance (user principal))
  (default-to u0 (map-get? user-balances user)))

(define-read-only (get-position (user principal) (position-id uint))
  (map-get? positions {user: user, id: position-id}))

(define-read-only (get-asset-price (asset (string-ascii 10)))
  (default-to u0 (map-get? asset-prices asset)))

(define-read-only (quote-open-position (user principal) (asset (string-ascii 10)) (size uint) (leverage uint))
  (let (
    (user-balance (default-to u0 (map-get? user-balances user)))
    (asset-price (default-to u0 (map-get? asset-prices asset)))
    (market-open (default-to false (map-get? market-status asset)))
    (valid-leverage (and (> leverage u0) (<= leverage MAX_LEVERAGE)))
    (required-margin (if valid-leverage (/ size leverage) u0))
    (base-fee (/ (* size (var-get platform-fee)) PRECISION))
    (referral-info (map-get? referral-relationships user))
    (has-referrer (match referral-info relationship (get has-referrer relationship) false))
    (discount (if has-referrer (/ (* base-fee REFEREE_DISCOUNT_RATE) PRECISION) u0))
    (fee (- base-fee discount))
    (total-cost (+ required-margin fee))
    (can-open (and market-open (> asset-price u0) (> size u0) valid-leverage (>= user-balance total-cost)))
  )
    (ok {
      asset-price: asset-price,
      required-margin: required-margin,
      base-fee: base-fee,
      discount: discount,
      fee: fee,
      total-cost: total-cost,
      can-open: can-open
    })))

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

(define-read-only (quote-close-position (user principal) (position-id uint) (price uint))
  (let (
    (position-data (unwrap! (map-get? positions {user: user, id: position-id}) ERR_POSITION_NOT_FOUND))
    (entry-price (get entry-price position-data))
    (size (get size position-data))
    (leverage (get leverage position-data))
    (margin (get margin position-data))
    (is-long (get is-long position-data))
    (price-change (if is-long (- price entry-price) (- entry-price price)))
    (pnl (/ (* size price-change leverage) PRECISION))
    (final-amount (+ margin pnl))
    (ratio (/ (* (+ margin pnl) PRECISION) margin))
    (liquidatable (< ratio LIQUIDATION_THRESHOLD))
  )
    (asserts! (> price u0) ERR_INVALID_AMOUNT)
    (ok {
      pnl: pnl,
      final-amount: final-amount,
      margin-ratio: ratio,
      liquidatable: liquidatable
    })))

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

(define-read-only (get-user-trading-stats (user principal))
  (default-to {total-trades: u0, winning-trades: u0, losing-trades: u0, total-pnl: 0, total-volume: u0, largest-win: u0, largest-loss: u0, avg-trade-duration: u0, last-trade-id: u0} (map-get? user-stats user)))

(define-read-only (get-trade-history (user principal) (trade-id uint))
  (map-get? position-history {user: user, trade-id: trade-id}))

(define-read-only (calculate-win-rate (user principal))
  (let (
    (stats (default-to {total-trades: u0, winning-trades: u0, losing-trades: u0, total-pnl: 0, total-volume: u0, largest-win: u0, largest-loss: u0, avg-trade-duration: u0, last-trade-id: u0} (map-get? user-stats user)))
    (total (get total-trades stats))
    (wins (get winning-trades stats))
  )
    (if (> total u0)
      (ok (/ (* wins u10000) total))
      (err ERR_NO_TRADING_HISTORY))))

(define-read-only (get-profit-loss-ratio (user principal))
  (let (
    (stats (default-to {total-trades: u0, winning-trades: u0, losing-trades: u0, total-pnl: 0, total-volume: u0, largest-win: u0, largest-loss: u0, avg-trade-duration: u0, last-trade-id: u0} (map-get? user-stats user)))
    (largest-win (get largest-win stats))
    (largest-loss (get largest-loss stats))
  )
    (if (and (> largest-win u0) (> largest-loss u0))
      (ok (/ (* largest-win u10000) largest-loss))
      (err ERR_NO_TRADING_HISTORY))))

(define-read-only (get-performance-summary (user principal))
  (let (
    (stats (default-to {total-trades: u0, winning-trades: u0, losing-trades: u0, total-pnl: 0, total-volume: u0, largest-win: u0, largest-loss: u0, avg-trade-duration: u0, last-trade-id: u0} (map-get? user-stats user)))
    (total-trades (get total-trades stats))
    (winning-trades (get winning-trades stats))
    (losing-trades (get losing-trades stats))
    (win-rate (if (> total-trades u0) (/ (* winning-trades u10000) total-trades) u0))
    (avg-pnl (if (> total-trades u0) (/ (get total-pnl stats) (to-int total-trades)) 0))
  )
    (ok {
      total-trades: total-trades,
      winning-trades: winning-trades,
      losing-trades: losing-trades,
      win-rate: win-rate,
      total-pnl: (get total-pnl stats),
      avg-pnl-per-trade: avg-pnl,
      total-volume: (get total-volume stats),
      largest-win: (get largest-win stats),
      largest-loss: (get largest-loss stats),
      avg-trade-duration: (get avg-trade-duration stats)
    })))

(define-read-only (get-recent-trades (user principal) (count uint))
  (let (
    (stats (default-to {total-trades: u0, winning-trades: u0, losing-trades: u0, total-pnl: 0, total-volume: u0, largest-win: u0, largest-loss: u0, avg-trade-duration: u0, last-trade-id: u0} (map-get? user-stats user)))
    (last-trade-id (get last-trade-id stats))
    (start-id (if (>= last-trade-id count) (- last-trade-id count) u0))
  )
    (if (> last-trade-id u0)
      (ok {last-trade-id: last-trade-id, start-from: (+ start-id u1)})
      (err ERR_NO_TRADING_HISTORY))))

(define-read-only (get-referral-relationship (user principal))
  (map-get? referral-relationships user))

(define-read-only (get-referrer-stats (referrer principal))
  (default-to {total-referrals: u0, active-referrals: u0, total-rewards-earned: u0, total-volume-generated: u0, tier: u1} (map-get? referrer-stats referrer)))

(define-read-only (get-unclaimed-rewards (user principal))
  (default-to u0 (map-get? unclaimed-rewards user)))

(define-read-only (calculate-referral-earnings (user principal))
  (let (
    (stats (default-to {total-referrals: u0, active-referrals: u0, total-rewards-earned: u0, total-volume-generated: u0, tier: u1} (map-get? referrer-stats user)))
    (total-earned (get total-rewards-earned stats))
    (unclaimed (default-to u0 (map-get? unclaimed-rewards user)))
    (claimed (- total-earned unclaimed))
  )
    (ok {
      total-earned: total-earned,
      claimed: claimed,
      unclaimed: unclaimed,
      tier: (get tier stats)
    })))

(define-read-only (get-referral-tier-info (user principal))
  (let (
    (stats (default-to {total-referrals: u0, active-referrals: u0, total-rewards-earned: u0, total-volume-generated: u0, tier: u1} (map-get? referrer-stats user)))
    (current-tier (get tier stats))
    (total-refs (get total-referrals stats))
    (next-tier-threshold (if (is-eq current-tier u1) TIER_2_THRESHOLD (if (is-eq current-tier u2) TIER_3_THRESHOLD u0)))
    (refs-needed (if (> next-tier-threshold u0) (- next-tier-threshold total-refs) u0))
  )
    (ok {
      current-tier: current-tier,
      total-referrals: total-refs,
      next-tier-threshold: next-tier-threshold,
      referrals-needed: refs-needed,
      reward-rate: (if (is-eq current-tier u3) (+ REFERRAL_REWARD_RATE TIER_3_BONUS) (if (is-eq current-tier u2) (+ REFERRAL_REWARD_RATE TIER_2_BONUS) REFERRAL_REWARD_RATE))
    })))

(begin
  (map-set asset-prices "BTC" u50000)
  (map-set asset-prices "ETH" u3000)
  (map-set asset-prices "SOL" u100)
  (map-set market-status "BTC" true)
  (map-set market-status "ETH" true)
  (map-set market-status "SOL" true)
)
