//
//  Camera.h
//  Asura
//
//  Created by Eux on 1/21/26.
//
#pragma once
#include "../Defines.h"
#include "Component.h"
#include "../Math/Vector2.h"
#include "../Math/Vector3.h"
#include "../Math/Engine.h"

enum m_eCameraType : int
{
    m_eCameraType_Game = 1,
    m_eCameraType_SceneView = 2,
    m_eCameraType_Preview = 4,
    m_eCameraType_VR = 8,
    m_eCameraType_Reflection = 16,
};

enum m_eCameraEye : int
{
    m_eCameraEye_Left = 0,
    m_eCameraEye_Right = 1,
    m_eCameraEye_Center = 2, // Camera.MonoOrStereoscopicEye.Mono
};

struct CameraFunctions_t
{
    // Unity internal calls (il2cpp_resolve_icall)
    void* (*GetCurrent)() = nullptr;
    void* (*GetMain)() = nullptr;
    float (*GetDepth)(void*) = nullptr;
    void (*SetDepth)(void*, float) = nullptr;
    float (*GetFieldOfView)(void*) = nullptr;
    void (*SetFieldOfView)(void*, float) = nullptr;
    int (*GetPixelWidth)(void*) = nullptr;
    int (*GetPixelHeight)(void*) = nullptr;
    void (*GetPixelRect)(void*, UnityRect&) = nullptr;

    void (*WorldToViewportPoint)(void*, const Vector3&, int, Vector3&) = nullptr;
    void (*WorldToScreenPoint)(void*, const Vector3&, int, Vector3&) = nullptr;
    void (*ScreenToWorldPoint)(void*, const Vector3&, int, Vector3&) = nullptr;

    void (*GetProjectionMatrix)(void*, Matrix4x4&) = nullptr;
    void (*GetWorldToCameraMatrix)(void*, Matrix4x4&) = nullptr;
    void (*GetCameraToWorldMatrix)(void*, Matrix4x4&) = nullptr;

    // Screen dimensions (UnityEngine.Screen::get_width / get_height)
    int (*GetScreenWidth)() = nullptr;
    int (*GetScreenHeight)() = nullptr;

    // Managed method fallbacks (when unused _Injected icalls are stripped on iOS)
    UnityRect (*GetPixelRectManaged)(void*, const void*) = nullptr;
    Vector3 (*WorldToViewportPointManaged)(void*, Vector3, int, const void*) = nullptr;
    Vector3 (*WorldToViewportPointManaged1)(void*, Vector3, const void*) = nullptr;
    Vector3 (*WorldToScreenPointManaged)(void*, Vector3, int, const void*) = nullptr;
    Vector3 (*WorldToScreenPointManaged1)(void*, Vector3, const void*) = nullptr;
    Vector3 (*ScreenToWorldPointManaged)(void*, Vector3, int, const void*) = nullptr;
    Vector3 (*ScreenToWorldPointManaged1)(void*, Vector3, const void*) = nullptr;

    Matrix4x4 (*GetProjectionMatrixManaged)(void*, const void*) = nullptr;
    Matrix4x4 (*GetWorldToCameraMatrixManaged)(void*, const void*) = nullptr;
    Matrix4x4 (*GetCameraToWorldMatrixManaged)(void*, const void*) = nullptr;
};

inline CameraFunctions_t CameraFunctions;

namespace Camera
{
    void Initialize();
    void TryResolveManagedFallbacks();
}

class CCamera : public CComponent
{
public:
    FORCEINLINE static CCamera* GetCurrent()
    {
        if (!CameraFunctions.GetCurrent)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.GetCurrent)
            return nullptr;

        return (CCamera*)CameraFunctions.GetCurrent();
    }

    FORCEINLINE static CCamera* GetMain()
    {
        if (!CameraFunctions.GetMain)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.GetMain)
            return nullptr;

        return (CCamera*)CameraFunctions.GetMain();
    }

    FORCEINLINE float GetDepth()
    {
        if (!CameraFunctions.GetDepth)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.GetDepth)
            return 0.0f;

        return CameraFunctions.GetDepth(this);
    }

    FORCEINLINE void SetDepth(float m_fValue)
    {
        if (!CameraFunctions.SetDepth)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.SetDepth)
            return;

        CameraFunctions.SetDepth(this, m_fValue);
    }

    FORCEINLINE float GetFieldOfView()
    {
        if (!CameraFunctions.GetFieldOfView)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.GetFieldOfView)
            return -1.0f;

        return CameraFunctions.GetFieldOfView(this);
    }

    FORCEINLINE void SetFieldOfView(float m_fValue)
    {
        if (!CameraFunctions.SetFieldOfView)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.SetFieldOfView)
            return;

        CameraFunctions.SetFieldOfView(this, m_fValue);
    }

    FORCEINLINE int GetPixelWidth()
    {
        if (!CameraFunctions.GetPixelWidth)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.GetPixelWidth)
            return 0;

        return CameraFunctions.GetPixelWidth(this);
    }

    FORCEINLINE int GetPixelHeight()
    {
        if (!CameraFunctions.GetPixelHeight)
            Camera::TryResolveManagedFallbacks();
        if (!CameraFunctions.GetPixelHeight)
            return 0;

        return CameraFunctions.GetPixelHeight(this);
    }

    FORCEINLINE void GetPixelRect(UnityRect& m_rOut)
    {
        if (CameraFunctions.GetPixelRect)
        {
            CameraFunctions.GetPixelRect(this, m_rOut);
            return;
        }

        Camera::TryResolveManagedFallbacks();
        if (CameraFunctions.GetPixelRectManaged)
        {
            m_rOut = CameraFunctions.GetPixelRectManaged(this, nullptr);
            return;
        }

        m_rOut = UnityRect(0.0f, 0.0f, (float)GetPixelWidth(), (float)GetPixelHeight());
    }

    FORCEINLINE UnityRect GetPixelRect()
    {
        UnityRect rOut;
        GetPixelRect(rOut);
        return rOut;
    }

    // =========================================================================
    // View / Projection Matrices
    // =========================================================================

    FORCEINLINE bool TryGetProjectionMatrix(Matrix4x4& m_mOut)
    {
        if (CameraFunctions.GetProjectionMatrix)
        {
            CameraFunctions.GetProjectionMatrix(this, m_mOut);
            return true;
        }

        Camera::TryResolveManagedFallbacks();
        if (CameraFunctions.GetProjectionMatrixManaged)
        {
            m_mOut = CameraFunctions.GetProjectionMatrixManaged(this, nullptr);
            return true;
        }

        return false;
    }

    FORCEINLINE void GetProjectionMatrix(Matrix4x4& m_mOut)
    {
        if (!TryGetProjectionMatrix(m_mOut))
            m_mOut = Matrix4x4::Identity();
    }

    FORCEINLINE Matrix4x4 GetProjectionMatrix()
    {
        Matrix4x4 mOut;
        GetProjectionMatrix(mOut);
        return mOut;
    }

    FORCEINLINE bool TryGetWorldToCameraMatrix(Matrix4x4& m_mOut)
    {
        if (CameraFunctions.GetWorldToCameraMatrix)
        {
            CameraFunctions.GetWorldToCameraMatrix(this, m_mOut);
            return true;
        }

        Camera::TryResolveManagedFallbacks();
        if (CameraFunctions.GetWorldToCameraMatrixManaged)
        {
            m_mOut = CameraFunctions.GetWorldToCameraMatrixManaged(this, nullptr);
            return true;
        }

        return false;
    }

    FORCEINLINE void GetWorldToCameraMatrix(Matrix4x4& m_mOut)
    {
        if (!TryGetWorldToCameraMatrix(m_mOut))
            m_mOut = Matrix4x4::Identity();
    }

    FORCEINLINE Matrix4x4 GetWorldToCameraMatrix()
    {
        Matrix4x4 mOut;
        GetWorldToCameraMatrix(mOut);
        return mOut;
    }

    FORCEINLINE Matrix4x4 GetViewMatrix()
    {
        return GetWorldToCameraMatrix();
    }

    FORCEINLINE bool TryGetCameraToWorldMatrix(Matrix4x4& m_mOut)
    {
        if (CameraFunctions.GetCameraToWorldMatrix)
        {
            CameraFunctions.GetCameraToWorldMatrix(this, m_mOut);
            return true;
        }

        Camera::TryResolveManagedFallbacks();
        if (CameraFunctions.GetCameraToWorldMatrixManaged)
        {
            m_mOut = CameraFunctions.GetCameraToWorldMatrixManaged(this, nullptr);
            return true;
        }

        return false;
    }

    FORCEINLINE void GetCameraToWorldMatrix(Matrix4x4& m_mOut)
    {
        if (!TryGetCameraToWorldMatrix(m_mOut))
            m_mOut = Matrix4x4::Identity();
    }

    FORCEINLINE Matrix4x4 GetCameraToWorldMatrix()
    {
        Matrix4x4 mOut;
        GetCameraToWorldMatrix(mOut);
        return mOut;
    }

    FORCEINLINE bool TryGetViewProjectionMatrix(Matrix4x4& m_mOutViewProj)
    {
        Matrix4x4 mProj, mView;
        if (!TryGetProjectionMatrix(mProj) || !TryGetWorldToCameraMatrix(mView))
            return false;

        m_mOutViewProj = mProj * mView;
        return true;
    }

    FORCEINLINE Matrix4x4 GetViewProjectionMatrix()
    {
        Matrix4x4 mViewProj;
        if (!TryGetViewProjectionMatrix(mViewProj))
            return Matrix4x4::Identity();

        return mViewProj;
    }

    // =========================================================================
    // Unity Native Coordinate Conversions (Bottom-Left Origin)
    // =========================================================================

    FORCEINLINE bool TryWorldToViewportPoint(const Vector3& m_vWorld, Vector3& m_vViewport, int m_iEye = m_eCameraEye_Center)
    {
        if (CameraFunctions.WorldToViewportPoint)
        {
            CameraFunctions.WorldToViewportPoint(this, m_vWorld, m_iEye, m_vViewport);
            return true;
        }

        Camera::TryResolveManagedFallbacks();
        if (CameraFunctions.WorldToViewportPointManaged)
        {
            m_vViewport = CameraFunctions.WorldToViewportPointManaged(this, m_vWorld, m_iEye, nullptr);
            return true;
        }
        if (CameraFunctions.WorldToViewportPointManaged1)
        {
            m_vViewport = CameraFunctions.WorldToViewportPointManaged1(this, m_vWorld, nullptr);
            return true;
        }

        Matrix4x4 mVP;
        if (TryGetViewProjectionMatrix(mVP))
        {
            const float clipW = mVP.m30 * m_vWorld.X + mVP.m31 * m_vWorld.Y + mVP.m32 * m_vWorld.Z + mVP.m33;
            const float clipX = mVP.m00 * m_vWorld.X + mVP.m01 * m_vWorld.Y + mVP.m02 * m_vWorld.Z + mVP.m03;
            const float clipY = mVP.m10 * m_vWorld.X + mVP.m11 * m_vWorld.Y + mVP.m12 * m_vWorld.Z + mVP.m13;
            if (FMath::Abs(clipW) > SMALL_NUMBER)
            {
                const float invW = 1.0f / clipW;
                m_vViewport.X = 0.5f + (clipX * invW) * 0.5f;
                m_vViewport.Y = 0.5f + (clipY * invW) * 0.5f;
                m_vViewport.Z = clipW;
                return true;
            }
        }

        return false;
    }

    FORCEINLINE void WorldToViewportPoint(const Vector3& m_vWorld, Vector3& m_vViewport, int m_iEye = m_eCameraEye_Center)
    {
        if (!TryWorldToViewportPoint(m_vWorld, m_vViewport, m_iEye))
            m_vViewport = Vector3::Zero();
    }

    FORCEINLINE Vector3 WorldToViewportPoint(const Vector3& m_vWorld, int m_iEye = m_eCameraEye_Center)
    {
        Vector3 vViewport;
        WorldToViewportPoint(m_vWorld, vViewport, m_iEye);
        return vViewport;
    }

    FORCEINLINE bool TryWorldToScreenPoint(const Vector3& m_vWorld, Vector3& m_vScreen, int m_iEye = m_eCameraEye_Center)
    {
        if (CameraFunctions.WorldToScreenPoint)
        {
            CameraFunctions.WorldToScreenPoint(this, m_vWorld, m_iEye, m_vScreen);
            return true;
        }

        Camera::TryResolveManagedFallbacks();
        if (CameraFunctions.WorldToScreenPointManaged)
        {
            m_vScreen = CameraFunctions.WorldToScreenPointManaged(this, m_vWorld, m_iEye, nullptr);
            return true;
        }
        if (CameraFunctions.WorldToScreenPointManaged1)
        {
            m_vScreen = CameraFunctions.WorldToScreenPointManaged1(this, m_vWorld, nullptr);
            return true;
        }

        // Fallback: compute Unity pixel coordinates from ViewportPoint + PixelRect / Screen dimensions
        Vector3 vViewport;
        if (TryWorldToViewportPoint(m_vWorld, vViewport, m_iEye))
        {
            UnityRect rPixel = GetPixelRect();
            float fW = rPixel.fWidth;
            float fH = rPixel.fHeight;
            if (fW <= 0.0f || fH <= 0.0f)
            {
                fW = CameraFunctions.GetScreenWidth ? (float)CameraFunctions.GetScreenWidth() : (float)(SCREEN_WIDTH * SCREEN_SCALE);
                fH = CameraFunctions.GetScreenHeight ? (float)CameraFunctions.GetScreenHeight() : (float)(SCREEN_HEIGHT * SCREEN_SCALE);
            }

            m_vScreen.X = rPixel.fX + vViewport.X * fW;
            m_vScreen.Y = rPixel.fY + vViewport.Y * fH;
            m_vScreen.Z = vViewport.Z;
            return true;
        }

        return false;
    }

    FORCEINLINE void WorldToScreenPoint(const Vector3& m_vWorld, Vector3& m_vScreen, int m_iEye = m_eCameraEye_Center)
    {
        if (!TryWorldToScreenPoint(m_vWorld, m_vScreen, m_iEye))
            m_vScreen = Vector3::Zero();
    }

    FORCEINLINE Vector3 WorldToScreenPoint(const Vector3& m_vWorld, int m_iEye = m_eCameraEye_Center)
    {
        Vector3 vScreen;
        WorldToScreenPoint(m_vWorld, vScreen, m_iEye);
        return vScreen;
    }

    FORCEINLINE void ScreenToWorldPoint(const Vector3& m_vScreen, Vector3& m_vWorld, int m_iEye = m_eCameraEye_Center)
    {
        if (CameraFunctions.ScreenToWorldPoint)
        {
            CameraFunctions.ScreenToWorldPoint(this, m_vScreen, m_iEye, m_vWorld);
            return;
        }

        Camera::TryResolveManagedFallbacks();
        if (CameraFunctions.ScreenToWorldPointManaged)
        {
            m_vWorld = CameraFunctions.ScreenToWorldPointManaged(this, m_vScreen, m_iEye, nullptr);
            return;
        }
        if (CameraFunctions.ScreenToWorldPointManaged1)
        {
            m_vWorld = CameraFunctions.ScreenToWorldPointManaged1(this, m_vScreen, nullptr);
            return;
        }

        m_vWorld = Vector3::Zero();
    }

    FORCEINLINE Vector3 ScreenToWorldPoint(const Vector3& m_vScreen, int m_iEye = m_eCameraEye_Center)
    {
        Vector3 vWorld;
        ScreenToWorldPoint(m_vScreen, vWorld, m_iEye);
        return vWorld;
    }

    // =========================================================================
    // ImGui Top-Left Coordinate Helpers (Auto Y-Flip & Behind-Camera Culling)
    // =========================================================================

    // Fast pure-math batch projection from a cached ViewProjection matrix (P * V).
    // Ideal for ImGui render threads: fetch GetViewProjectionMatrix() once per frame,
    // then project all entities/bones without per-point IL2CPP calls.
    static FORCEINLINE bool WorldToScreen(
        const Matrix4x4& m_mViewProj,
        const Vector3& m_vWorld,
        Vector3& m_vOutScreen,
        float m_fDisplayWidth = SCREEN_WIDTH,
        float m_fDisplayHeight = SCREEN_HEIGHT)
    {
        const float clipW = m_mViewProj.m30 * m_vWorld.X +
                            m_mViewProj.m31 * m_vWorld.Y +
                            m_mViewProj.m32 * m_vWorld.Z +
                            m_mViewProj.m33;
        if (clipW < 0.001f)
            return false;

        const float clipX = m_mViewProj.m00 * m_vWorld.X +
                            m_mViewProj.m01 * m_vWorld.Y +
                            m_mViewProj.m02 * m_vWorld.Z +
                            m_mViewProj.m03;
        const float clipY = m_mViewProj.m10 * m_vWorld.X +
                            m_mViewProj.m11 * m_vWorld.Y +
                            m_mViewProj.m12 * m_vWorld.Z +
                            m_mViewProj.m13;

        const float invW = 1.0f / clipW;
        const float ndcX = clipX * invW;
        const float ndcY = clipY * invW;

        m_vOutScreen.X = (0.5f + ndcX * 0.5f) * m_fDisplayWidth;
        m_vOutScreen.Y = (0.5f - ndcY * 0.5f) * m_fDisplayHeight;
        m_vOutScreen.Z = clipW;
        return true;
    }

    static FORCEINLINE bool WorldToScreen(
        const Matrix4x4& m_mViewProj,
        const Vector3& m_vWorld,
        Vector2& m_vOutScreen,
        float m_fDisplayWidth = SCREEN_WIDTH,
        float m_fDisplayHeight = SCREEN_HEIGHT)
    {
        Vector3 vTmp;
        if (!WorldToScreen(m_mViewProj, m_vWorld, vTmp, m_fDisplayWidth, m_fDisplayHeight))
            return false;

        m_vOutScreen.X = vTmp.X;
        m_vOutScreen.Y = vTmp.Y;
        return true;
    }

    // Direct instance projection into ImGui top-left coordinates (io.DisplaySize).
    // Automatically handles Retina scaling, dynamic resolution (Screen.SetResolution),
    // iPad letterbox viewports, Y-axis inversion, and behind-camera culling.
    FORCEINLINE bool WorldToImGui(
        const Vector3& m_vWorld,
        Vector3& m_vOutScreen,
        float m_fDisplayWidth = SCREEN_WIDTH,
        float m_fDisplayHeight = SCREEN_HEIGHT,
        int m_iEye = m_eCameraEye_Center)
    {
        if (CameraFunctions.WorldToScreenPoint || CameraFunctions.WorldToScreenPointManaged || CameraFunctions.WorldToScreenPointManaged1)
        {
            Vector3 vRaw;
            if (!TryWorldToScreenPoint(m_vWorld, vRaw, m_iEye) || vRaw.Z < 0.001f)
                return false;

            if (!CameraFunctions.GetScreenWidth || !CameraFunctions.GetScreenHeight)
                Camera::TryResolveManagedFallbacks();

            float fRefWidth = CameraFunctions.GetScreenWidth ? (float)CameraFunctions.GetScreenWidth() : 0.0f;
            float fRefHeight = CameraFunctions.GetScreenHeight ? (float)CameraFunctions.GetScreenHeight() : 0.0f;

            if (fRefWidth <= 0.0f || fRefHeight <= 0.0f)
            {
                fRefWidth = (float)GetPixelWidth();
                fRefHeight = (float)GetPixelHeight();
            }
            if (fRefWidth <= 0.0f || fRefHeight <= 0.0f)
            {
                fRefWidth = m_fDisplayWidth * (float)SCREEN_SCALE;
                fRefHeight = m_fDisplayHeight * (float)SCREEN_SCALE;
            }

            if (fRefWidth <= 0.0f || fRefHeight <= 0.0f)
                return false;

            m_vOutScreen.X = (vRaw.X / fRefWidth) * m_fDisplayWidth;
            m_vOutScreen.Y = (1.0f - (vRaw.Y / fRefHeight)) * m_fDisplayHeight;
            m_vOutScreen.Z = vRaw.Z;
            return true;
        }

        Vector3 vViewport;
        if (TryWorldToViewportPoint(m_vWorld, vViewport, m_iEye))
        {
            if (vViewport.Z < 0.001f)
                return false;

            m_vOutScreen.X = vViewport.X * m_fDisplayWidth;
            m_vOutScreen.Y = (1.0f - vViewport.Y) * m_fDisplayHeight;
            m_vOutScreen.Z = vViewport.Z;
            return true;
        }

        Matrix4x4 mVP;
        if (TryGetViewProjectionMatrix(mVP))
            return WorldToScreen(mVP, m_vWorld, m_vOutScreen, m_fDisplayWidth, m_fDisplayHeight);

        return false;
    }

    FORCEINLINE bool WorldToImGui(
        const Vector3& m_vWorld,
        Vector2& m_vOutScreen,
        float m_fDisplayWidth = SCREEN_WIDTH,
        float m_fDisplayHeight = SCREEN_HEIGHT,
        int m_iEye = m_eCameraEye_Center)
    {
        Vector3 vTmp;
        if (!WorldToImGui(m_vWorld, vTmp, m_fDisplayWidth, m_fDisplayHeight, m_iEye))
            return false;

        m_vOutScreen.X = vTmp.X;
        m_vOutScreen.Y = vTmp.Y;
        return true;
    }
};
