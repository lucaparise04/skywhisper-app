import Foundation
// i18n:no-archivo lista de nombres propios que se dan al motor: no sale en pantalla

/// Lista base del corrector de nombres: nombres públicos de tecnología y negocio, escritos aquí a mano (nada copiado de otra app).
/// Entra **solo** en `NameCorrector`: el sesgo de vocabulario del motor ya va lleno (223 piezas) y esta lista no se le manda.
/// Los datos del usuario no están aquí: su vocabulario y sus sustituciones llegan desde sus ajustes.
public enum BaseNames {
    public static let all: [String] = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

    static let text = """
    OpenAI
    Anthropic
    Claude
    Claude Code
    Claude Opus
    Claude Sonnet
    Claude Haiku
    ChatGPT
    Gemini
    DeepMind
    DeepSeek
    Mistral
    Llama
    Perplexity
    Midjourney
    Stable Diffusion
    ElevenLabs
    HeyGen
    Runway
    Hugging Face
    LangChain
    LlamaIndex
    Ollama
    Cursor
    Copilot
    GitHub Copilot
    Windsurf
    Replit
    Lovable
    Whisper
    Pinecone
    Weaviate
    Qdrant
    Cohere
    Grok
    Suno
    Sora
    Firefly
    Ideogram
    Descript
    Synthesia
    OpenRouter
    Replicate
    Vercel
    Netlify
    Cloudflare
    GitHub
    GitLab
    Bitbucket
    Docker
    Kubernetes
    Terraform
    Ansible
    Jenkins
    Supabase
    Firebase
    PostgreSQL
    Postgres
    MySQL
    MongoDB
    Redis
    SQLite
    Elasticsearch
    Kafka
    RabbitMQ
    GraphQL
    TypeScript
    JavaScript
    Node.js
    Next.js
    React
    Vue
    Angular
    Svelte
    Astro
    Nuxt
    Tailwind
    Bootstrap
    Prisma
    Drizzle
    tRPC
    FastAPI
    Django
    Laravel
    Symfony
    SwiftUI
    Xcode
    Kotlin
    Golang
    Python
    PyTorch
    TensorFlow
    Jupyter
    NumPy
    Pandas
    Visual Studio Code
    VS Code
    JetBrains
    IntelliJ
    PyCharm
    Neovim
    Homebrew
    npm
    pnpm
    Webpack
    Vite
    Turbopack
    ESLint
    Prettier
    Playwright
    Cypress
    Vitest
    Storybook
    Figma
    Postman
    Sentry
    Datadog
    Grafana
    Prometheus
    Nginx
    DigitalOcean
    Hetzner
    Heroku
    Railway
    Fly.io
    AWS
    Amazon Web Services
    Azure
    Google Cloud
    Coolify
    Tailscale
    WireGuard
    OpenSSH
    Ubuntu
    Debian
    Fedora
    macOS
    iOS
    Android
    Chrome
    Firefox
    Safari
    Salesforce
    HubSpot
    Zoho
    Pipedrive
    Intercom
    Zendesk
    Freshdesk
    Shopify
    WooCommerce
    WordPress
    Wix
    Squarespace
    Webflow
    Framer
    Stripe
    PayPal
    Revolut
    Klarna
    Adyen
    Mailchimp
    Brevo
    Sendinblue
    ActiveCampaign
    ConvertKit
    Substack
    Calendly
    Typeform
    Airtable
    Notion
    Trello
    Asana
    ClickUp
    Jira
    Confluence
    Slack
    Zoom
    Microsoft Teams
    Google Meet
    Loom
    Canva
    Miro
    Dropbox
    OneDrive
    Google Drive
    Gmail
    Outlook
    Zapier
    n8n
    GoHighLevel
    ManyChat
    Hotjar
    Semrush
    Ahrefs
    Google Analytics
    Google Ads
    Facebook
    Instagram
    TikTok
    LinkedIn
    YouTube
    Twitter
    WhatsApp
    Telegram
    Discord
    Reddit
    Pinterest
    Snapchat
    Twitch
    Spotify
    Netflix
    Amazon
    Microsoft
    Google
    Tesla
    SpaceX
    Nvidia
    Samsung
    Huawei
    Xiaomi
    Uber
    Airbnb
    Glovo
    Cabify
    Mercado Libre
    MercadoPago
    Rakuten
    Alibaba
    AliExpress
    Shein
    Zalando
    Mercadona
    Inditex
    Telefónica
    Santander
    BBVA
    CaixaBank
    Fiverr
    Upwork
    Hostinger
    GoDaddy
    Namecheap
    Typefully
    Buffer
    Hootsuite
    Linktree
    Gumroad
    Teachable
    Kajabi
    Hotmart
    Skool
    Udemy
    Coursera
    Duolingo
    Eventbrite
    Twilio
    SendGrid
    Mailgun
    Postmark
    Resend
    Segment
    Mixpanel
    Amplitude
    Hugging Face Hub
    Kaggle
    Colab
    Anaconda
    Docker Compose
    Portainer
    Traefik
    Caddy
    Cloudinary
    Contentful
    Strapi
    Sanity
    Directus
    Appwrite
    PocketBase
    Clerk
    Auth0
    Okta
    Keycloak
    LastPass
    Bitwarden
    NordVPN
    ProtonMail
    Proton
    Signal
    Obsidian
    Logseq
    Evernote
    Todoist
    Raycast
    Alfred
    Warp
    iTerm
    Homebrew Cask
    TestFlight
    App Store
    Google Play
    Play Store
    Poste Italiane
    Intesa Sanpaolo
    UniCredit
    Mediaset
    Fondimpresa
    Infojobs
    Idealista
    Fotocasa
    Wallapop
    Vinted
    Bizum
    Nubank
    Mercado Pago
    Binance
    Coinbase
    Kraken
    MetaMask
    Ethereum
    Bitcoin
    Solana
    Chainlink
    Polygon
    Notion Calendar
    Google Sheets
    Google Docs
    Google Workspace
    Microsoft Office
    Excel
    PowerPoint
    SharePoint
    Power BI
    Tableau
    Looker
    Metabase
    Snowflake
    Databricks
    BigQuery
    Redshift
    Airflow
    dbt
    Fivetran
    Zapier Tables
    Make.com
    Pabbly
    Bubble
    Glide
    Softr
    Retool
    Xano
    Adalo
    FlutterFlow
    Flutter
    React Native
    Expo
    Ionic
    Electron
    Tauri
    Deno
    Bun
    NestJS
    Fastify
    Hono
    Zod
    Zustand
    Redux
    Jotai
    TanStack
    Radix
    shadcn
    Framer Motion
    Three.js
    Blender
    Unity
    Unreal Engine
    Godot
    Photoshop
    Illustrator
    Premiere Pro
    After Effects
    DaVinci Resolve
    Final Cut Pro
    CapCut
    Lightroom
    Audacity
    OBS Studio
    Streamlabs
    """
}
