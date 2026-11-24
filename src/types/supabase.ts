export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "14.18"
  }
  public: {
    Tables: {
      allowed_signup_domains: {
        Row: {
          apex_domain: string
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          modified_by_user_id: string
          modified_datetime_utc: string
        }
        Insert: {
          apex_domain: string
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
        }
        Update: {
          apex_domain?: string
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
        }
        Relationships: [
          {
            foreignKeyName: "allowed_signup_domains_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "allowed_signup_domains_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      bug_reports: {
        Row: {
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          message: string | null
          modified_by_user_id: string
          modified_datetime_utc: string
          profile_id: string | null
          subject: string | null
        }
        Insert: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          message?: string | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id?: string | null
          subject?: string | null
        }
        Update: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          message?: string | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id?: string | null
          subject?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "bug_reports_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bug_reports_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bug_reports_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      caption_saves: {
        Row: {
          caption_id: string
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          modified_by_user_id: string
          modified_datetime_utc: string
          profile_id: string
        }
        Insert: {
          caption_id: string
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id: string
        }
        Update: {
          caption_id?: string
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "caption_saved_caption_id_fkey"
            columns: ["caption_id"]
            isOneToOne: false
            referencedRelation: "captions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "caption_saved_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "caption_saved_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "caption_saved_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      caption_votes: {
        Row: {
          caption_id: string
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          is_from_study: boolean | null
          modified_by_user_id: string
          modified_datetime_utc: string
          profile_id: string
          vote_value: number
        }
        Insert: {
          caption_id: string
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          is_from_study?: boolean | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id: string
          vote_value: number
        }
        Update: {
          caption_id?: string
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          is_from_study?: boolean | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id?: string
          vote_value?: number
        }
        Relationships: [
          {
            foreignKeyName: "caption_votes_caption_id_fkey"
            columns: ["caption_id"]
            isOneToOne: false
            referencedRelation: "captions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "caption_votes_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "caption_votes_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "caption_votes_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      captions: {
        Row: {
          caption_request_id: number | null
          content: string | null
          created_by_client_id: string | null
          created_by_user_id: string | null
          created_datetime_utc: string
          humor_flavor_id: number | null
          id: string
          image_alignment_score: number | null
          image_alignment_score_reasoning: Json | null
          image_id: string
          is_featured: boolean
          is_public: boolean
          like_count: number
          llm_prompt_chain_id: number | null
          metadata: Json | null
          modified_by_client_id: string | null
          modified_by_user_id: string | null
          modified_datetime_utc: string
          profile_id: string | null
        }
        Insert: {
          caption_request_id?: number | null
          content?: string | null
          created_by_client_id?: string | null
          created_by_user_id?: string | null
          created_datetime_utc?: string
          humor_flavor_id?: number | null
          id?: string
          image_alignment_score?: number | null
          image_alignment_score_reasoning?: Json | null
          image_id: string
          is_featured?: boolean
          is_public?: boolean
          like_count?: number
          llm_prompt_chain_id?: number | null
          metadata?: Json | null
          modified_by_client_id?: string | null
          modified_by_user_id?: string | null
          modified_datetime_utc?: string
          profile_id?: string | null
        }
        Update: {
          caption_request_id?: number | null
          content?: string | null
          created_by_client_id?: string | null
          created_by_user_id?: string | null
          created_datetime_utc?: string
          humor_flavor_id?: number | null
          id?: string
          image_alignment_score?: number | null
          image_alignment_score_reasoning?: Json | null
          image_id?: string
          is_featured?: boolean
          is_public?: boolean
          like_count?: number
          llm_prompt_chain_id?: number | null
          metadata?: Json | null
          modified_by_client_id?: string | null
          modified_by_user_id?: string | null
          modified_datetime_utc?: string
          profile_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "captions_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "captions_humor_flavor_id_fkey"
            columns: ["humor_flavor_id"]
            isOneToOne: false
            referencedRelation: "humor_flavors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "captions_image_id_fkey"
            columns: ["image_id"]
            isOneToOne: false
            referencedRelation: "images"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "captions_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "captions_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      common_use_categories: {
        Row: {
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          modified_by_user_id: string
          modified_datetime_utc: string
          name: string | null
        }
        Insert: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name?: string | null
        }
        Update: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "common_use_categories_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "common_use_categories_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      common_use_category_image_mappings: {
        Row: {
          common_use_category_id: number | null
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          image_id: string | null
          modified_by_user_id: string
          modified_datetime_utc: string
        }
        Insert: {
          common_use_category_id?: number | null
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          image_id?: string | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
        }
        Update: {
          common_use_category_id?: number | null
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          image_id?: string | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
        }
        Relationships: [
          {
            foreignKeyName: "common_use_category_image_mappings_common_use_category_id_fkey"
            columns: ["common_use_category_id"]
            isOneToOne: false
            referencedRelation: "common_use_categories"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "common_use_category_image_mappings_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "common_use_category_image_mappings_image_id_fkey"
            columns: ["image_id"]
            isOneToOne: false
            referencedRelation: "images"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "common_use_category_image_mappings_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      dorms: {
        Row: {
          created_at: string | null
          created_by_user_id: string
          created_datetime_utc: string
          full_name: string
          id: number
          modified_by_user_id: string
          modified_datetime_utc: string
          short_name: string
          university_id: number
          updated_at: string | null
        }
        Insert: {
          created_at?: string | null
          created_by_user_id?: string
          created_datetime_utc?: string
          full_name: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          short_name: string
          university_id: number
          updated_at?: string | null
        }
        Update: {
          created_at?: string | null
          created_by_user_id?: string
          created_datetime_utc?: string
          full_name?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          short_name?: string
          university_id?: number
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "dorms_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "dorms_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "dorms_university_id_fkey"
            columns: ["university_id"]
            isOneToOne: false
            referencedRelation: "universities"
            referencedColumns: ["id"]
          },
        ]
      }
      humor_flavors: {
        Row: {
          created_by_user_id: string
          created_datetime_utc: string
          description: string | null
          id: number
          is_pinned: boolean
          modified_by_user_id: string
          modified_datetime_utc: string
          slug: string
        }
        Insert: {
          created_by_user_id?: string
          created_datetime_utc?: string
          description?: string | null
          id?: number
          is_pinned?: boolean
          modified_by_user_id?: string
          modified_datetime_utc?: string
          slug: string
        }
        Update: {
          created_by_user_id?: string
          created_datetime_utc?: string
          description?: string | null
          id?: number
          is_pinned?: boolean
          modified_by_user_id?: string
          modified_datetime_utc?: string
          slug?: string
        }
        Relationships: [
          {
            foreignKeyName: "humor_flavors_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "humor_flavors_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      images: {
        Row: {
          additional_context: string | null
          celebrity_recognition: string | null
          created_by_client_id: string | null
          created_by_user_id: string | null
          created_datetime_utc: string
          embedding: string | null
          id: string
          image_description: string | null
          is_common_use: boolean | null
          is_public: boolean | null
          modified_by_client_id: string | null
          modified_by_user_id: string | null
          modified_datetime_utc: string
          profile_id: string | null
          url: string | null
        }
        Insert: {
          additional_context?: string | null
          celebrity_recognition?: string | null
          created_by_client_id?: string | null
          created_by_user_id?: string | null
          created_datetime_utc?: string
          embedding?: string | null
          id?: string
          image_description?: string | null
          is_common_use?: boolean | null
          is_public?: boolean | null
          modified_by_client_id?: string | null
          modified_by_user_id?: string | null
          modified_datetime_utc?: string
          profile_id?: string | null
          url?: string | null
        }
        Update: {
          additional_context?: string | null
          celebrity_recognition?: string | null
          created_by_client_id?: string | null
          created_by_user_id?: string | null
          created_datetime_utc?: string
          embedding?: string | null
          id?: string
          image_description?: string | null
          is_common_use?: boolean | null
          is_public?: boolean | null
          modified_by_client_id?: string | null
          modified_by_user_id?: string | null
          modified_datetime_utc?: string
          profile_id?: string | null
          url?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "images_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "images_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "images_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      llm_models: {
        Row: {
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          is_temperature_supported: boolean
          llm_provider_id: number
          modified_by_user_id: string
          modified_datetime_utc: string
          name: string
          provider_model_id: string
        }
        Insert: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          is_temperature_supported?: boolean
          llm_provider_id: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name: string
          provider_model_id: string
        }
        Update: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          is_temperature_supported?: boolean
          llm_provider_id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name?: string
          provider_model_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "llm_models_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "llm_models_llm_provider_id_fkey"
            columns: ["llm_provider_id"]
            isOneToOne: false
            referencedRelation: "llm_providers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "llm_models_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      llm_providers: {
        Row: {
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          modified_by_user_id: string
          modified_datetime_utc: string
          name: string
        }
        Insert: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name: string
        }
        Update: {
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name?: string
        }
        Relationships: [
          {
            foreignKeyName: "llm_providers_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "llm_providers_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      profile_dorm_mappings: {
        Row: {
          created_at: string | null
          created_by_user_id: string
          created_datetime_utc: string
          dorm_id: number
          id: number
          modified_by_user_id: string
          modified_datetime_utc: string
          profile_id: string
          updated_at: string | null
        }
        Insert: {
          created_at?: string | null
          created_by_user_id?: string
          created_datetime_utc?: string
          dorm_id: number
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id: string
          updated_at?: string | null
        }
        Update: {
          created_at?: string | null
          created_by_user_id?: string
          created_datetime_utc?: string
          dorm_id?: number
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          profile_id?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "profile_dorm_mappings_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profile_dorm_mappings_dorm_id_fkey"
            columns: ["dorm_id"]
            isOneToOne: false
            referencedRelation: "dorms"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profile_dorm_mappings_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profile_dorm_mappings_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          created_by_user_id: string
          created_datetime_utc: string
          email: string | null
          first_name: string | null
          id: string
          is_in_study: boolean
          is_matrix_admin: boolean
          is_student_brain_member: boolean | null
          is_superadmin: boolean
          last_name: string | null
          modified_by_user_id: string
          modified_datetime_utc: string
          notify_new_study_email: boolean | null
          notify_new_study_phone_call: boolean | null
          notify_new_study_sms: boolean | null
        }
        Insert: {
          created_by_user_id?: string
          created_datetime_utc?: string
          email?: string | null
          first_name?: string | null
          id: string
          is_in_study?: boolean
          is_matrix_admin?: boolean
          is_student_brain_member?: boolean | null
          is_superadmin?: boolean
          last_name?: string | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
          notify_new_study_email?: boolean | null
          notify_new_study_phone_call?: boolean | null
          notify_new_study_sms?: boolean | null
        }
        Update: {
          created_by_user_id?: string
          created_datetime_utc?: string
          email?: string | null
          first_name?: string | null
          id?: string
          is_in_study?: boolean
          is_matrix_admin?: boolean
          is_student_brain_member?: boolean | null
          is_superadmin?: boolean
          last_name?: string | null
          modified_by_user_id?: string
          modified_datetime_utc?: string
          notify_new_study_email?: boolean | null
          notify_new_study_phone_call?: boolean | null
          notify_new_study_sms?: boolean | null
        }
        Relationships: [
          {
            foreignKeyName: "profiles_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      universities: {
        Row: {
          created_at: string | null
          created_by_user_id: string
          created_datetime_utc: string
          id: number
          modified_by_user_id: string
          modified_datetime_utc: string
          name: string
          updated_at: string | null
        }
        Insert: {
          created_at?: string | null
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name: string
          updated_at?: string | null
        }
        Update: {
          created_at?: string | null
          created_by_user_id?: string
          created_datetime_utc?: string
          id?: number
          modified_by_user_id?: string
          modified_datetime_utc?: string
          name?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "universities_created_by_user_id_fkey"
            columns: ["created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "universities_modified_by_user_id_fkey"
            columns: ["modified_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      arena_content_candidates: { Args: never; Returns: Json }
      arena_day_recap: { Args: { p_day: string }; Returns: Json }
      arena_export_preferences: { Args: { p_round_id?: string }; Returns: Json }
      arena_get_state: { Args: { p_round_id?: string }; Returns: Json }
      arena_history: { Args: { p_month?: string }; Returns: Json }
      arena_publish_round: {
        Args: { p_caption_ids: string[]; p_day: string }
        Returns: string
      }
      arena_record_event: {
        Args: { p_name: string; p_round_id: string }
        Returns: undefined
      }
      arena_start_round: { Args: { p_round_id: string }; Returns: Json }
      arena_submit_choice: {
        Args: {
          p_position: number
          p_round_id: string
          p_selected_entry_id: string
        }
        Returns: Json
      }
      arena_top_picks: { Args: never; Returns: Json }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {},
  },
} as const
