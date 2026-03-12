;; BuildEdu DAO - Decentralized School Construction Crowdfunding Platform
;; A DAO-driven platform for crowdfunding classroom construction projects
;; Users can create funding campaigns, contribute funds, vote on proposals, and track construction progress

;; =============================================================================
;; ERROR CONSTANTS
;; =============================================================================

(define-constant ERR-NOT-AUTHORIZED (err u1000))
(define-constant ERR-CAMPAIGN-NOT-FOUND (err u1001))
(define-constant ERR-CAMPAIGN-EXPIRED (err u1002))
(define-constant ERR-CAMPAIGN-FUNDED (err u1003))
(define-constant ERR-INVALID-AMOUNT (err u1004))
(define-constant ERR-INSUFFICIENT-FUNDS (err u1005))
(define-constant ERR-ALREADY-VOTED (err u1006))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u1007))
(define-constant ERR-VOTING-PERIOD-ENDED (err u1008))
(define-constant ERR-INVALID-MILESTONE (err u1009))
(define-constant ERR-MILESTONE-NOT-APPROVED (err u1010))

;; =============================================================================
;; CONSTANTS
;; =============================================================================

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-CAMPAIGN-DURATION u144) ;; 1 day in blocks
(define-constant MAX-CAMPAIGN-DURATION u1440) ;; 10 days in blocks
(define-constant MIN-FUNDING-GOAL u1000000) ;; 1 STX minimum
(define-constant VOTING-DURATION u288) ;; 2 days in blocks
(define-constant DAO-FEE-PERCENTAGE u2) ;; 2% fee

;; =============================================================================
;; DATA VARIABLES
;; =============================================================================

(define-data-var campaign-counter uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var total-funds-raised uint u0)
(define-data-var dao-treasury uint u0)

;; =============================================================================
;; DATA MAPS
;; =============================================================================

;; Campaign data structure
(define-map campaigns
  { campaign-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    current-funding: uint,
    deadline: uint,
    school-location: (string-ascii 100),
    is-active: bool,
    is-funded: bool,
    milestone-count: uint,
    completed-milestones: uint
  }
)

;; Track user contributions to campaigns
(define-map contributions
  { campaign-id: uint, contributor: principal }
  { amount: uint, block-contributed: uint }
)

;; Track total contributions per user per campaign
(define-map user-campaign-totals
  { campaign-id: uint, contributor: principal }
  { total-contributed: uint }
)

;; DAO governance proposals
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: (string-ascii 20),
    target-campaign: (optional uint),
    votes-for: uint,
    votes-against: uint,
    voting-deadline: uint,
    is-active: bool,
    is-executed: bool
  }
)

;; Track voting on proposals
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, voting-power: uint }
)

;; Milestone tracking for campaigns
(define-map campaign-milestones
  { campaign-id: uint, milestone-id: uint }
  {
    description: (string-ascii 200),
    funding-required: uint,
    is-completed: bool,
    completion-date: (optional uint),
    evidence-hash: (optional (buff 32))
  }
)

;; Track user's voting power based on contributions
(define-map user-voting-power
  { user: principal }
  { power: uint, last-updated: uint }
)

;; =============================================================================
;; PRIVATE FUNCTIONS
;; =============================================================================

(define-private (calculate-dao-fee (amount uint))
  (/ (* amount DAO-FEE-PERCENTAGE) u100)
)

(define-private (update-voting-power (user principal) (contribution uint))
  (let
    (
      (current-power (default-to u0 (get power (map-get? user-voting-power { user: user }))))
      (new-power (+ current-power contribution))
    )
    (map-set user-voting-power
      { user: user }
      { power: new-power, last-updated: stacks-block-height }
    )
  )
)

(define-private (is-campaign-expired (campaign-id uint))
  (match (map-get? campaigns { campaign-id: campaign-id })
    campaign-data (>= stacks-block-height (get deadline campaign-data))
    true
  )
)

(define-private (get-user-voting-power (user principal))
  (default-to u0 (get power (map-get? user-voting-power { user: user })))
)

;; =============================================================================
;; PUBLIC FUNCTIONS
;; =============================================================================

;; Create a new school construction campaign
(define-public (create-campaign 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (funding-goal uint)
  (duration uint)
  (school-location (string-ascii 100))
  (milestone-count uint)
)
  (let
    (
      (campaign-id (+ (var-get campaign-counter) u1))
      (deadline (+ stacks-block-height duration))
    )
    (asserts! (>= funding-goal MIN-FUNDING-GOAL) ERR-INVALID-AMOUNT)
    (asserts! (and (>= duration MIN-CAMPAIGN-DURATION) (<= duration MAX-CAMPAIGN-DURATION)) ERR-INVALID-AMOUNT)
    (asserts! (> milestone-count u0) ERR-INVALID-MILESTONE)
    
    (map-set campaigns
      { campaign-id: campaign-id }
      {
        creator: tx-sender,
        title: title,
        description: description,
        funding-goal: funding-goal,
        current-funding: u0,
        deadline: deadline,
        school-location: school-location,
        is-active: true,
        is-funded: false,
        milestone-count: milestone-count,
        completed-milestones: u0
      }
    )
    
    (var-set campaign-counter campaign-id)
    (ok campaign-id)
  )
)

;; Contribute funds to a campaign
(define-public (contribute-to-campaign (campaign-id uint) (amount uint))
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
      (current-contribution (default-to u0 (get total-contributed (map-get? user-campaign-totals { campaign-id: campaign-id, contributor: tx-sender }))))
      (new-total-contribution (+ current-contribution amount))
      (new-campaign-funding (+ (get current-funding campaign-data) amount))
      (dao-fee (calculate-dao-fee amount))
      (net-contribution (- amount dao-fee))
    )
    (asserts! (get is-active campaign-data) ERR-CAMPAIGN-NOT-FOUND)
    (asserts! (not (is-campaign-expired campaign-id)) ERR-CAMPAIGN-EXPIRED)
    (asserts! (not (get is-funded campaign-data)) ERR-CAMPAIGN-FUNDED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer STX from contributor
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update DAO treasury with fee
    (var-set dao-treasury (+ (var-get dao-treasury) dao-fee))
    
    ;; Record individual contribution
    (map-set contributions
      { campaign-id: campaign-id, contributor: tx-sender }
      { amount: net-contribution, block-contributed: stacks-block-height }
    )
    
    ;; Update user's total contribution to this campaign
    (map-set user-campaign-totals
      { campaign-id: campaign-id, contributor: tx-sender }
      { total-contributed: new-total-contribution }
    )
    
    ;; Update campaign funding
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign-data {
        current-funding: new-campaign-funding,
        is-funded: (>= new-campaign-funding (get funding-goal campaign-data))
      })
    )
    
    ;; Update contributor's voting power
    (update-voting-power tx-sender net-contribution)
    
    ;; Update total funds raised
    (var-set total-funds-raised (+ (var-get total-funds-raised) net-contribution))
    
    (ok true)
  )
)

;; Create a milestone for a campaign
(define-public (create-milestone
  (campaign-id uint)
  (milestone-id uint)
  (description (string-ascii 200))
  (funding-required uint)
)
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get creator campaign-data)) ERR-NOT-AUTHORIZED)
    (asserts! (<= milestone-id (get milestone-count campaign-data)) ERR-INVALID-MILESTONE)
    
    (map-set campaign-milestones
      { campaign-id: campaign-id, milestone-id: milestone-id }
      {
        description: description,
        funding-required: funding-required,
        is-completed: false,
        completion-date: none,
        evidence-hash: none
      }
    )
    
    (ok true)
  )
)

;; Submit milestone completion evidence
(define-public (submit-milestone-evidence
  (campaign-id uint)
  (milestone-id uint)
  (evidence-hash (buff 32))
)
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
      (milestone-data (unwrap! (map-get? campaign-milestones { campaign-id: campaign-id, milestone-id: milestone-id }) ERR-INVALID-MILESTONE))
    )
    (asserts! (is-eq tx-sender (get creator campaign-data)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-completed milestone-data)) ERR-INVALID-MILESTONE)
    
    (map-set campaign-milestones
      { campaign-id: campaign-id, milestone-id: milestone-id }
      (merge milestone-data {
        is-completed: true,
        completion-date: (some stacks-block-height),
        evidence-hash: (some evidence-hash)
      })
    )
    
    ;; Update completed milestones count
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign-data {
        completed-milestones: (+ (get completed-milestones campaign-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Create a DAO governance proposal
(define-public (create-proposal
  (title (string-ascii 100))
  (description (string-ascii 500))
  (proposal-type (string-ascii 20))
  (target-campaign (optional uint))
)
  (let
    (
      (proposal-id (+ (var-get proposal-counter) u1))
      (voting-deadline (+ stacks-block-height VOTING-DURATION))
      (user-power (get-user-voting-power tx-sender))
    )
    (asserts! (> user-power u0) ERR-NOT-AUTHORIZED)
    
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: tx-sender,
        title: title,
        description: description,
        proposal-type: proposal-type,
        target-campaign: target-campaign,
        votes-for: u0,
        votes-against: u0,
        voting-deadline: voting-deadline,
        is-active: true,
        is-executed: false
      }
    )
    
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

;; Vote on a DAO proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let
    (
      (proposal-data (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
      (user-power (get-user-voting-power tx-sender))
      (existing-vote (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender }))
    )
    (asserts! (> user-power u0) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active proposal-data) ERR-PROPOSAL-NOT-FOUND)
    (asserts! (< stacks-block-height (get voting-deadline proposal-data)) ERR-VOTING-PERIOD-ENDED)
    (asserts! (is-none existing-vote) ERR-ALREADY-VOTED)
    
    ;; Record the vote
    (map-set proposal-votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote, voting-power: user-power }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal-data {
        votes-for: (if vote (+ (get votes-for proposal-data) user-power) (get votes-for proposal-data)),
        votes-against: (if vote (get votes-against proposal-data) (+ (get votes-against proposal-data) user-power))
      })
    )
    
    (ok true)
  )
)

;; Withdraw funds from completed campaign (for campaign creator)
(define-public (withdraw-campaign-funds (campaign-id uint))
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
      (withdrawal-amount (get current-funding campaign-data))
    )
    (asserts! (is-eq tx-sender (get creator campaign-data)) ERR-NOT-AUTHORIZED)
    (asserts! (get is-funded campaign-data) ERR-INSUFFICIENT-FUNDS)
    (asserts! (>= (get completed-milestones campaign-data) u1) ERR-MILESTONE-NOT-APPROVED)
    (asserts! (> withdrawal-amount u0) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer funds to campaign creator
    (try! (as-contract (stx-transfer? withdrawal-amount tx-sender (get creator campaign-data))))
    
    ;; Mark campaign as inactive
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign-data {
        is-active: false,
        current-funding: u0
      })
    )
    
    (ok withdrawal-amount)
  )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS
;; =============================================================================

(define-read-only (get-campaign (campaign-id uint))
  (map-get? campaigns { campaign-id: campaign-id })
)

(define-read-only (get-user-contribution (campaign-id uint) (user principal))
  (map-get? user-campaign-totals { campaign-id: campaign-id, contributor: user })
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-milestone (campaign-id uint) (milestone-id uint))
  (map-get? campaign-milestones { campaign-id: campaign-id, milestone-id: milestone-id })
)

(define-read-only (get-user-vote (proposal-id uint) (user principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: user })
)

(define-read-only (get-voting-power (user principal))
  (get-user-voting-power user)
)

(define-read-only (get-campaign-counter)
  (var-get campaign-counter)
)

(define-read-only (get-proposal-counter)
  (var-get proposal-counter)
)

(define-read-only (get-total-funds-raised)
  (var-get total-funds-raised)
)

(define-read-only (get-dao-treasury)
  (var-get dao-treasury)
)

(define-read-only (is-campaign-active (campaign-id uint))
  (match (map-get? campaigns { campaign-id: campaign-id })
    campaign-data (and 
      (get is-active campaign-data)
      (not (is-campaign-expired campaign-id))
      (not (get is-funded campaign-data))
    )
    false
  )
)
