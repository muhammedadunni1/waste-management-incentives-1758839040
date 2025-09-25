;; Waste Management Incentives Contract
;; Track recycling activities and distribute token rewards for environmental participation

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-ALREADY-REGISTERED (err u402))
(define-constant ERR-USER-NOT-FOUND (err u403))
(define-constant ERR-INVALID-AMOUNT (err u404))
(define-constant ERR-INSUFFICIENT-BALANCE (err u405))
(define-constant ERR-ACTIVITY-NOT-FOUND (err u406))
(define-constant ERR-ALREADY-CLAIMED (err u407))
(define-constant ERR-INVALID-WASTE-TYPE (err u408))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-REWARD-AMOUNT u1000)
(define-constant BASE-REWARD u10)
(define-constant BONUS-MULTIPLIER u2)

;; Data Variables
(define-data-var total-participants uint u0)
(define-data-var total-activities uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var contract-balance uint u10000)

;; Data Maps
(define-map participants
  { user: principal }
  {
    registered: bool,
    total-activities: uint,
    total-rewards: uint,
    last-activity: uint,
    reputation-score: uint
  }
)

(define-map activities
  { activity-id: uint }
  {
    user: principal,
    waste-type: (string-ascii 50),
    amount: uint,
    timestamp: uint,
    reward-amount: uint,
    verified: bool,
    claimed: bool
  }
)

(define-map user-activities
  { user: principal, activity-index: uint }
  { activity-id: uint }
)

(define-map waste-type-multipliers
  { waste-type: (string-ascii 50) }
  { multiplier: uint }
)

(define-map monthly-stats
  { user: principal, month: uint }
  {
    activities: uint,
    rewards: uint,
    waste-amount: uint
  }
)

;; Initialize waste type multipliers
(map-set waste-type-multipliers { waste-type: "plastic" } { multiplier: u15 })
(map-set waste-type-multipliers { waste-type: "paper" } { multiplier: u10 })
(map-set waste-type-multipliers { waste-type: "glass" } { multiplier: u20 })
(map-set waste-type-multipliers { waste-type: "metal" } { multiplier: u25 })
(map-set waste-type-multipliers { waste-type: "organic" } { multiplier: u8 })
(map-set waste-type-multipliers { waste-type: "electronics" } { multiplier: u50 })

;; Private Functions
(define-private (is-valid-waste-type (waste-type (string-ascii 50)))
  (is-some (map-get? waste-type-multipliers { waste-type: waste-type }))
)

(define-private (calculate-reward (amount uint) (waste-type (string-ascii 50)) (user-reputation uint))
  (let (
    (base-calculation (* amount BASE-REWARD))
    (type-multiplier (default-to u10 (get multiplier (map-get? waste-type-multipliers { waste-type: waste-type }))))
    (reputation-bonus (if (> user-reputation u100) BONUS-MULTIPLIER u1))
    (calculated-reward (/ (* base-calculation type-multiplier reputation-bonus) u100))
  )
    (if (> calculated-reward MAX-REWARD-AMOUNT)
      MAX-REWARD-AMOUNT
      calculated-reward
    )
  )
)

(define-private (get-current-month)
  (/ stacks-block-height u144) ;; Approximate blocks per day * 30
)

(define-private (update-user-reputation (user principal))
  (let (
    (user-data (unwrap! (map-get? participants { user: user }) (err u0)))
    (current-activities (get total-activities user-data))
    (new-reputation (+ (get reputation-score user-data) u1))
  )
    (map-set participants
      { user: user }
      (merge user-data { reputation-score: new-reputation })
    )
    (ok new-reputation)
  )
)

;; Public Functions
(define-public (register-participant)
  (let (
    (user tx-sender)
    (existing-user (map-get? participants { user: user }))
  )
    (if (is-some existing-user)
      ERR-ALREADY-REGISTERED
      (begin
        (map-set participants
          { user: user }
          {
            registered: true,
            total-activities: u0,
            total-rewards: u0,
            last-activity: stacks-block-height,
            reputation-score: u10
          }
        )
        (var-set total-participants (+ (var-get total-participants) u1))
        (ok u1)
      )
    )
  )
)

(define-public (submit-activity (waste-type (string-ascii 50)) (amount uint))
  (let (
    (user tx-sender)
    (activity-id (+ (var-get total-activities) u1))
    (user-data (unwrap! (map-get? participants { user: user }) ERR-USER-NOT-FOUND))
    (user-reputation (get reputation-score user-data))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (is-valid-waste-type waste-type) ERR-INVALID-WASTE-TYPE)
    (asserts! (get registered user-data) ERR-USER-NOT-FOUND)
    
    (let (
      (reward-amount (calculate-reward amount waste-type user-reputation))
      (current-month (get-current-month))
      (user-activity-count (get total-activities user-data))
    )
      ;; Create activity record
      (map-set activities
        { activity-id: activity-id }
        {
          user: user,
          waste-type: waste-type,
          amount: amount,
          timestamp: stacks-block-height,
          reward-amount: reward-amount,
          verified: false,
          claimed: false
        }
      )
      
      ;; Link activity to user
      (map-set user-activities
        { user: user, activity-index: user-activity-count }
        { activity-id: activity-id }
      )
      
      ;; Update user stats
      (map-set participants
        { user: user }
        (merge user-data {
          total-activities: (+ user-activity-count u1),
          last-activity: stacks-block-height
        })
      )
      
      ;; Update monthly stats
      (let (
        (current-month-stats (default-to { activities: u0, rewards: u0, waste-amount: u0 }
                               (map-get? monthly-stats { user: user, month: current-month })))
      )
        (map-set monthly-stats
          { user: user, month: current-month }
          {
            activities: (+ (get activities current-month-stats) u1),
            rewards: (+ (get rewards current-month-stats) reward-amount),
            waste-amount: (+ (get waste-amount current-month-stats) amount)
          }
        )
      )
      
      ;; Update global counters
      (var-set total-activities activity-id)
      
      ;; Update reputation
      (unwrap-panic (update-user-reputation user))
      
      (ok activity-id)
    )
  )
)

(define-public (verify-activity (activity-id uint))
  (let (
    (activity-data (unwrap! (map-get? activities { activity-id: activity-id }) ERR-ACTIVITY-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (get verified activity-data)) ERR-ALREADY-CLAIMED)
    
    (map-set activities
      { activity-id: activity-id }
      (merge activity-data { verified: true })
    )
    
    (ok true)
  )
)

(define-public (claim-reward (activity-id uint))
  (let (
    (activity-data (unwrap! (map-get? activities { activity-id: activity-id }) ERR-ACTIVITY-NOT-FOUND))
    (user (get user activity-data))
    (reward-amount (get reward-amount activity-data))
    (user-data (unwrap! (map-get? participants { user: user }) ERR-USER-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender user) ERR-NOT-AUTHORIZED)
    (asserts! (get verified activity-data) ERR-NOT-AUTHORIZED)
    (asserts! (not (get claimed activity-data)) ERR-ALREADY-CLAIMED)
    (asserts! (>= (var-get contract-balance) reward-amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Update activity as claimed
    (map-set activities
      { activity-id: activity-id }
      (merge activity-data { claimed: true })
    )
    
    ;; Update user total rewards
    (map-set participants
      { user: user }
      (merge user-data {
        total-rewards: (+ (get total-rewards user-data) reward-amount)
      })
    )
    
    ;; Update contract balance and distributed rewards
    (var-set contract-balance (- (var-get contract-balance) reward-amount))
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) reward-amount))
    
    (ok reward-amount)
  )
)

;; Read-only functions
(define-read-only (get-participant-info (user principal))
  (map-get? participants { user: user })
)

(define-read-only (get-activity-info (activity-id uint))
  (map-get? activities { activity-id: activity-id })
)

(define-read-only (get-user-activity (user principal) (activity-index uint))
  (map-get? user-activities { user: user, activity-index: activity-index })
)

(define-read-only (get-monthly-stats (user principal) (month uint))
  (map-get? monthly-stats { user: user, month: month })
)

(define-read-only (get-contract-stats)
  {
    total-participants: (var-get total-participants),
    total-activities: (var-get total-activities),
    total-rewards-distributed: (var-get total-rewards-distributed),
    contract-balance: (var-get contract-balance)
  }
)

(define-read-only (get-waste-type-multiplier (waste-type (string-ascii 50)))
  (map-get? waste-type-multipliers { waste-type: waste-type })
)

(define-read-only (calculate-potential-reward (amount uint) (waste-type (string-ascii 50)) (user principal))
  (let (
    (user-data (map-get? participants { user: user }))
    (user-reputation (default-to u10 (get reputation-score user-data)))
  )
    (calculate-reward amount waste-type user-reputation)
  )
)

